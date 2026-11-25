# Generates the "facade" that exports the classes listed in [spinbind] classes.
#
# spinel --ext-entry can only export module `def self.xxx` methods, so class new and
# public instance methods are wrapped as typed module functions in a generated
# build/spinbind/spinbind_facade.rb:
#
#   module SpinbindFacade
#     #: (Integer) -> TodoList
#     def self.todo_list__new(cap) = TodoList.new(cap)
#     #: (TodoList, String) -> Integer
#     def self.todo_list__add(self_, title) = self_.add(title)
#   end
#
# Public methods come from the method table printed by `spinel --ext-class C`,
# locations and param names from `--emit-types`, types from the inline RBS above each def.
require "json"

module Spinbind
  # Maps one facade function back to what it wraps.
  class FacadeFn
    attr_reader :cls, :rmeth, :role, :name, :location, :block

    # role: "ctor" (new), "method", "cmethod", "fn" (block-taking module function; cls is the module).
    # location: the RBS annotation in the original source. block: block Sig, or nil.
    def initialize(cls, rmeth, role, name, location, block = nil, procs = {})
      @cls = cls
      @rmeth = rmeth
      @role = role
      @name = name
      @location = location
      @block = block
      @procs = procs
    end

    # Proc param name -> [Sig, nullable]. In the facade function each becomes three integers
    # (spb_<name>_fp / spb_<name>_ctx / spb_<name>_rel).
    attr_reader :procs
    # [Sig, nullable] for a Proc-returning method (the facade function returns a Proc table index).
    attr_accessor :ret_proc
    # For "proc_call" / "proc_drop": the role of the method that returned the Proc.
    attr_accessor :proc_of

    def entry
      Facade::MODULE + "." + @name
    end
  end

  module Facade
    MODULE = "SpinbindFacade"
    # Declares the shim functions (FFI) called from inside blocks.
    BLOCK_MODULE = "SpinbindBlock"
    # Slots for handing block arguments that are objects to the shim. Spinel's FFI can't pass Ruby
    # objects as pointers, so the block stores them here and the shim calls take_* from C.
    SLOT_MODULE = "SpinbindSlot"
    # Holds the host function pointer and state of a Proc param; its finalizer signals release.
    CALLBACK_CLASS = "SpinbindCallback"
    # Table of Procs returned by methods, keyed by the index handed to the host.
    PROCS_MODULE = "SpinbindProcs"
    # concurrent: pool of Spinel Threads that run host requests taken from the shim's queue.
    POOL_MODULE = "SpinbindPool"
    # Minimum pool size, kept even when idle; the shim's SPB__POOL_MIN is generated from it.
    POOL_MIN = 2
    FILE = "spinbind_facade.rb"

    # Reads each exported class's method table and writes the facade Ruby.
    # Returns [facade_path, FacadeFns, exported parents, wrapped entries, hidden entries]
    # (facade_path is nil when no facade is needed).
    def self.generate(config, tc, flags, scratch)
      warnings = []
      errors = []
      fns = []
      # ffi: SpinbindBlock ffi_func lines; slots: SpinbindSlot body; takes: exported take_* names;
      # helpers: facade functions that build lambdas for Proc params;
      # registry: SpinbindProcs body; procfns: facade functions that call / release returned Procs.
      ffi = { "ffi" => [], "slots" => [], "takes" => [], "helpers" => [], "registry" => [], "procfns" => [] }
      body = ""
      # Build method tables first so missing classes are reported by name.
      tables = {}
      missing = []
      # class id -> name and class id -> superclass id (to find inherited methods' owners and initialize).
      hier = { "names" => {}, "supers" => {} }
      config.classes.each do |cls|
        rows = method_rows(config, tc, flags, scratch, cls, hier)
        if rows.nil?
          missing.push(cls)
        else
          tables[cls] = rows
        end
      end
      unless missing.empty?
        raise Error, "[spinbind] classes not found: #{missing.join(", ")} (check that they are top-level classes reachable by require from the entry)"
      end
      defs = instance_defs(config, tc, flags, scratch)
      config.classes.each do |cls|
        rows = tables[cls]
        # Block-taking methods appear twice (without / with block); only the first row is used.
        # Keys distinguish instance (Cls#m) and class (Cls.m) methods, which may share a name.
        with_block = rows.select { |r| r[4] }.map { |r| (r[3] ? "." : "#") + r[0] }.uniq
        seen = []
        rows.each do |r|
          name = r[0]
          key = (r[3] ? "." : "#") + name
          # Operators (==, +, [] ...) and setters (name=) can't be facade function names or plain calls.
          unless plain_method_name?(name)
            unless seen.include?(key)
              warnings.push("#{cls}#{key}: skipped, since operators and setters cannot be exported yet (add a method with a plain name to export it)")
              seen.push(key)
            end
            next
          end
          if seen.include?(key)
            next if with_block.include?(key)
            errors.push("#{cls}#{key}: methods with optional or rest arguments cannot be exported")
            next
          end
          seen.push(key)
          begin
            body += member_source(config, cls, r, defs, hier, fns, errors, warnings, with_block.include?(key), ffi)
          rescue Error => e
            errors.push("#{cls}##{name}: " + e.message)
          end
        end
        if fns.none? { |f| f.cls == cls && f.role == "ctor" }
          errors.push("#{cls}: new not found (private_class_method :new and inheriting from built-in classes are not supported)")
        end
      end
      # Block-taking module functions (annotated with a block type). spinel inlines block-taking methods
      # into their callers, so they can't be exported directly; the facade calls them with a block.
      wrapped = []
      config.entries.each do |ent|
        d = defs[ent]
        next if d.nil?
        sig = Rbs.annotation_at(d.file, d.line, config.root)
        next if sig.nil? || (sig.block.nil? && sig.proc_indexes.empty? && !Rbs.proc_type?(sig.ret))
        dot = ent.index(".")
        mod = ent[0, dot]
        meth = ent[dot + 1, ent.length - dot - 1]
        fname = Names.snake(mod) + "__" + Names.meth_ident(meth)
        pp = proc_parts(config, fname, d.params, sig.params, ent, errors, ffi)
        next if pp.nil?
        call = "#{mod}.#{meth}(#{d.params.map { |n| pp[2][n] || n }.join(", ")})"
        r = sig.block.nil? ? [pp[0], pp[1], call] : block_call(config, fname, pp[0], pp[1], call, sig.block, ent, errors, ffi)
        next if r.nil?
        call = r[2]
        call = "(#{call}; nil)" if Types.base(sig.ret) == "void"
        fn = FacadeFn.new(mod, meth, "fn", fname, sig.location, sig.block, pp[3])
        pr = proc_ret(config, fn, sig, call, ent, errors, ffi, fns)
        next if pr.nil?
        fns.push(fn)
        wrapped.push(ent)
        body += fn_source(fn, mod, r[0], r[1], pr[1], pr[0])
      end

      warnings.each { |w| $stderr.puts "spinbind: warning: " + w }
      raise Error, "some class methods cannot be exported:\n  " + errors.join("\n  ") unless errors.empty?
      # No classes, no block/Proc functions and not concurrent: no facade, use the original entry.
      return [nil, [], {}, []] if fns.empty? && config.concurrent == 0

      rel = config.entry
      rel = rel[0, rel.length - 3] if rel.end_with?(".rb")
      path = File.join(scratch, FILE)
      cbclass = ""
      unless ffi["helpers"].empty?
        # The release proc is built in a separate method: built alongside the lambda it would share
        # its environment and keep SpinbindCallback alive forever.
        ffi["ffi"].push("  ffi_func :spb__cbrel_#{config.lib_name}, [:size_t, :size_t], :void\n")
        ffi["helpers"].push("  def self.spb_fin(spb_rel, spb_ctx) = proc { |_spb_id| #{BLOCK_MODULE}.spb__cbrel_#{config.lib_name}(spb_rel, spb_ctx) }\n")
        cbclass = "class #{CALLBACK_CLASS}\n" \
                  "  #: (Integer, Integer) -> void\n  def initialize(fp, ctx)\n    @fp = fp\n    @ctx = ctx\n  end\n\n" \
                  "  #: () -> Integer\n  def fp = @fp\n\n  #: () -> Integer\n  def ctx = @ctx\nend\n\n"
      end
      blocks = ffi["ffi"].empty? ? "" : "module #{BLOCK_MODULE}\n#{ffi["ffi"].join}end\n\n"
      slots = ffi["slots"].empty? ? "" : "module #{SLOT_MODULE}\n#{ffi["slots"].join}end\n\n"
      registry = ffi["registry"].empty? ? "" : "module #{PROCS_MODULE}\n  @next = 0\n#{ffi["registry"].join}end\n\n"
      pool = config.concurrent > 0 ? pool_source(config.lib_name) : ""
      File.write(path, "# Generated by spinbind. Do not edit.\n" \
                       "require_relative \"../../#{rel}\"\n\n" + slots + blocks + cbclass + registry + pool +
                       "module #{MODULE}\n#{body}#{ffi["procfns"].join}#{ffi["helpers"].join}end\n")
      hidden = ffi["takes"].map { |t| SLOT_MODULE + "." + t }
      hidden.push(POOL_MODULE + ".start") if config.concurrent > 0
      [path, fns, exported_parents(config, tables, hier), wrapped, hidden]
    end

    # concurrent: pool of Spinel Threads running host requests. Each Thread takes a request from the
    # shim's queue (spb__take_<lib>, blocking on a worker; returns within 1 ms so other Threads on the
    # same worker get a turn) and runs it (spb__exec_<lib>, _try inside the world). After taking one,
    # it adds a Thread if no other is waiting (spb__grow_<lib>), so a waiter always remains even under
    # concurrent or nested calls from blocks. After ~50 idle rounds (~50 ms), Threads above the minimum
    # retire (spb__retire_<lib>). hold: whether this Thread kept the queue-watcher role after finishing,
    # so follow-up requests are picked up without waking a sleeping Thread.
    def self.pool_source(lib)
      <<RB
module #{POOL_MODULE}
  ffi_func :spb__take_#{lib}, [:size_t], :size_t, blocking: true
  ffi_func :spb__grow_#{lib}, [], :size_t
  ffi_func :spb__retire_#{lib}, [], :size_t
  ffi_func :spb__exec_#{lib}, [:size_t], :size_t
  ffi_func :spb__bwait_#{lib}, [:size_t], :size_t, blocking: true

  def self.serve
    hold = 0
    idle = 0
    loop do
      r = #{POOL_MODULE}.spb__take_#{lib}(hold)
      hold = 0
      if r == 1
        idle += 1
        break if idle >= 50 && #{POOL_MODULE}.spb__retire_#{lib} == 1
        Thread.pass
      else
        idle = 0
        Thread.new { #{POOL_MODULE}.serve } if #{POOL_MODULE}.spb__grow_#{lib} == 1
        hold = #{POOL_MODULE}.spb__exec_#{lib}(r)
      end
    end
    nil
  end

  # Waits for the host's block / Proc function, 1 ms at a time, yielding to other Threads on the same worker.
  def self.await(j)
    while #{POOL_MODULE}.spb__bwait_#{lib}(j) == 0
      Thread.pass
    end
    nil
  end

  #: (Integer) -> Integer
  def self.start(n)
    i = 0
    while i < n
      Thread.new { #{POOL_MODULE}.serve }
      i += 1
    end
    n
  end
end

RB
    end

    # Block param / return kinds and their FFI types. Integers and pointers use :size_t, since
    # FFI's :long is C long, which is 32-bit on Windows.
    BLOCK_ARG_KINDS = ["int", "float", "bool", "str", "obj"]
    BLOCK_RET_FFI = { "void" => ":void", "int" => ":size_t", "float" => ":double", "bool" => ":bool", "str" => ":binstr" }

    # Makes the facade call a block-taking method with a block. The block calls the shim function
    # spb__blk_<lib>_<facade_fn> over FFI, which calls the host function. The host function pointer
    # and state arrive as the facade function's last two integers (spb_blk_fp / spb_blk_ctx).
    # Returns [param names, param RBS, call with block], or nil (with an error) for unsupported types.
    def self.block_call(config, fname, names, rbs_params, call, block, label, errors, ffi)
      g = block_glue(config, fname, "spb__blk_" + config.lib_name + "_" + fname, block, label, errors, ffi, "spb_blk_fp", "spb_blk_ctx")
      return nil if g.nil?
      bl = g[0].empty? ? "" : "|#{g[0].join(", ")}| "
      call2 = "#{call} { #{bl}#{g[1]} }"
      [names + ["spb_blk_fp", "spb_blk_ctx"], rbs_params + ["Integer", "Integer"], call2]
    end

    # Body of a block (or lambda): passes args via slots or FFI and calls the shim function ffn.
    # Pushes ffn's declaration to ffi["ffi"] and returns [block param names, body], or nil on unsupported types.
    # id names the slots and must match the shim's sp_SpinbindSlot_s_take_<id>_<i>.
    def self.block_glue(config, id, ffn, block, label, errors, ffi, fp, ctx)
      specs = []
      args = []
      bnames = []
      puts_ = []
      i = 0
      while i < block.params.length
        p = block.params[i]
        k = Types.kind_of(p, config.classes)
        b = "spb_b#{i}"
        bnames.push(b)
        if k.nil? || k[1] || !BLOCK_ARG_KINDS.include?(k[0])
          errors.push("#{label}: block argument type `#{p}` cannot be passed (Integer / Float / bool / String / class in classes; not nilable)")
          return nil
        end
        if k[0] == "int"
          specs.push(":size_t")
          args.push(b)
        elsif k[0] == "float"
          specs.push(":double")
          args.push(b)
        elsif k[0] == "bool"
          specs.push(":bool")
          args.push(b)
        elsif k[0] == "str"
          specs.push(":binstr", ":size_t")
          args.push(b, b + ".bytesize")
        else
          # Objects go through a slot, not an FFI arg.
          slot = "#{id}_#{i}"
          ffi["slots"].push("  @#{slot} = nil\n" \
                            "  #: (#{k[2]}) -> void\n  def self.put_#{slot}(o) = (@#{slot} = o; nil)\n" \
                            "  #: () -> #{k[2]}?\n  def self.take_#{slot} = (v = @#{slot}; @#{slot} = nil; v)\n")
          ffi["takes"].push("take_" + slot)
          puts_.push("#{SLOT_MODULE}.put_#{slot}(#{b}); ")
        end
        i += 1
      end
      rk = Types.base(block.ret) == "void" ? ["void", false, ""] : Types.kind_of(block.ret, config.classes)
      ret = rk.nil? || rk[1] ? nil : BLOCK_RET_FFI[rk[0]]
      if ret.nil?
        errors.push("#{label}: block return type `#{block.ret}` cannot be passed (void / Integer / Float / bool / String)")
        return nil
      end
      if config.concurrent > 0
        # concurrent: split the host call into submit (ffn), wait (SpinbindPool.await, yielding to other
        # Threads on the worker instead of blocking in C) and fetch the result (ffn__end, which raises host exceptions).
        ffi["ffi"].push("  ffi_func :#{ffn}, [:size_t, :size_t#{specs.map { |x| ", " + x }.join}], :size_t\n")
        ffi["ffi"].push("  ffi_func :#{ffn}__end, [:size_t], #{ret}\n")
        return [bnames, "#{puts_.join}spb_j = #{BLOCK_MODULE}.#{ffn}(#{fp}, #{ctx}#{args.map { |x| ", " + x }.join}); " \
                        "#{POOL_MODULE}.await(spb_j); #{BLOCK_MODULE}.#{ffn}__end(spb_j)"]
      end
      ffi["ffi"].push("  ffi_func :#{ffn}, [:size_t, :size_t#{specs.map { |x| ", " + x }.join}], #{ret}\n")
      [bnames, "#{puts_.join}#{BLOCK_MODULE}.#{ffn}(#{fp}, #{ctx}#{args.map { |x| ", " + x }.join})"]
    end

    # Replaces each Proc param (stored by the core and called later) with three integers: host function
    # pointer, state and release function (spb_<name>_fp / _ctx / _rel). The original method gets a lambda
    # built in the facade that captures a SpinbindCallback; its finalizer tells the host to release once
    # the lambda is collected.
    # Returns [param names, param RBS, original name -> arg expr, name -> Sig], or nil on error.
    def self.proc_parts(config, fname, names, rbs, label, errors, ffi)
      out_n = []
      out_r = []
      argmap = {}
      procs = {}
      lib = config.lib_name
      names.each_with_index do |n, i|
        t = rbs[i]
        if t.nil? || !Rbs.proc_type?(t)
          out_n.push(n)
          out_r.push(t)
          next
        end
        psig = Rbs.proc_sig(t, label)
        unless psig.block.nil?
          errors.push("#{label}: Proc types that take a block cannot be exported yet")
          return nil
        end
        id = fname + "_" + n
        g = block_glue(config, id, "spb__cb_#{lib}_#{id}", psig, "argument #{n} of #{label}", errors, ffi, "spb_h.fp", "spb_h.ctx")
        return nil if g.nil?
        lam = g[0].empty? ? "-> { #{g[1]} }" : "->(#{g[0].join(", ")}) { #{g[1]} }"
        ffi["helpers"].push("  def self.spb_mk_#{id}(spb_fp, spb_ctx, spb_rel)\n" \
                            "    spb_h = #{CALLBACK_CLASS}.new(spb_fp, spb_ctx)\n" \
                            "    ObjectSpace.define_finalizer(spb_h, #{MODULE}.spb_fin(spb_rel, spb_ctx))\n" \
                            "    #{lam}\n  end\n")
        out_n.push("spb_#{n}_fp", "spb_#{n}_ctx", "spb_#{n}_rel")
        out_r.push("Integer", "Integer", "Integer")
        mk = "#{MODULE}.spb_mk_#{id}(spb_#{n}_fp, spb_#{n}_ctx, spb_#{n}_rel)"
        # Nilable Proc: a NULL (0) function pointer means nil.
        argmap[n] = Rbs.nullable_proc?(t) ? "(spb_#{n}_fp == 0 ? nil : #{mk})" : mk
        procs[n] = [psig, Rbs.nullable_proc?(t)]
      end
      [out_n, out_r, argmap, procs]
    end

    # Nearest exported ancestor of each exported class ("" if none), skipping unexported ones
    # (Puppy < Dog < Animal with Dog unexported: Puppy's parent is Animal).
    def self.exported_parents(config, tables, hier)
      parents = {}
      config.classes.each do |cls|
        rows = tables[cls]
        parent = ""
        unless rows.nil? || rows.empty?
          cur = hier["supers"][rows[0][5]]
          while parent == "" && !cur.nil? && cur >= 0
            n = hier["names"][cur]
            break if n.nil?
            parent = n if config.classes.include?(n)
            cur = hier["supers"][cur]
          end
        end
        parents[cls] = parent
      end
      parents
    end

    # Class method (def self.xxx). The facade calls Cls.xxx on the subclass itself, so new / self in an
    # inherited class method refer to the subclass. The annotation is searched up from the defining class,
    # since spinel may specialize for subclasses so the table's owner differs from the class with the def.
    def self.cmethod_source(config, cls, r, defs, hier, fns, errors, warnings, takes_block, ffi)
      name = r[0]
      d = nil
      cur = r[2]
      while d.nil? && !cur.nil? && cur >= 0
        cname = hier["names"][cur]
        break if cname.nil?
        d = defs[cname + "." + name]
        cur = hier["supers"][cur]
      end
      if d.nil?
        errors.push("#{cls}.#{name}: class method definition not found (define it with def self.#{name})")
        return ""
      end
      sig = Rbs.annotation_at(d.file, d.line, config.root)
      if sig.nil?
        errors.push("#{cls}.#{name}: missing inline RBS annotation (spinel infers `#: #{d.signature}`; make it private_class_method if it should not be exported)")
        return ""
      end
      fname = Names.snake(cls) + "__s__" + Names.meth_ident(name)
      pp = proc_parts(config, fname, d.params, sig.params, "#{cls}.#{name}", errors, ffi)
      return "" if pp.nil?
      call = "#{cls}.#{name}(#{d.params.map { |n| pp[2][n] || n }.join(", ")})"
      b = block_parts(config, "#{cls}.#{name}", fname, pp[0], pp[1], call, sig, takes_block, errors, warnings, ffi)
      return "" if b.nil?
      call = b[2]
      call = "(#{call}; nil)" if Types.base(sig.ret) == "void"
      fn = FacadeFn.new(cls, name, "cmethod", fname, sig.location, sig.block, pp[3])
      pr = proc_ret(config, fn, sig, call, "#{cls}.#{name}", errors, ffi, fns)
      return "" if pr.nil?
      fns.push(fn)
      fn_source(fn, cls, b[0], b[1], pr[1], pr[0])
    end

    # Usable as an identifier: starts with a lowercase letter or _, alphanumerics and _, optional trailing ? or !.
    def self.plain_method_name?(name)
      return false if name.empty?
      first = name[0]
      return false unless (first >= "a" && first <= "z") || first == "_"
      last = name.length - 1
      i = 0
      while i < name.length
        ch = name[i]
        ok = (ch >= "a" && ch <= "z") || (ch >= "A" && ch <= "Z") || (ch >= "0" && ch <= "9") || ch == "_"
        ok = true if i == last && i > 0 && (ch == "?" || ch == "!")
        return false unless ok
        i += 1
      end
      true
    end

    # Facade Ruby for one method table row ("" if not exported).
    def self.member_source(config, cls, r, defs, hier, fns, errors, warnings, takes_block, ffi)
      name = r[0]
      if r[3]
        return cmethod_source(config, cls, r, defs, hier, fns, errors, warnings, takes_block, ffi) unless name == "new"
        # Look up initialize through superclasses to use an inherited one's params.
        d = nil
        cur = r[5]
        while d.nil? && !cur.nil? && cur >= 0
          cname = hier["names"][cur]
          break if cname.nil?
          d = defs[cname + "#initialize"]
          cur = hier["supers"][cur]
        end
        sig = d.nil? ? Sig.new([], "void", "#{cls}.new") : Rbs.annotation_at(d.file, d.line, config.root)
        if sig.nil?
          errors.push("#{cls}#initialize: missing inline RBS annotation (spinel infers `#: #{d.signature}`; write void as the return type)")
          return ""
        end
        params = d.nil? ? [] : d.params
        fname = Names.snake(cls) + "__new"
        pp = proc_parts(config, fname, params, sig.params, "#{cls}.new", errors, ffi)
        return "" if pp.nil?
        fn = FacadeFn.new(cls, "new", "ctor", fname, sig.location, nil, pp[3])
        fns.push(fn)
        return fn_source(fn, cls, pp[0], pp[1], cls, "#{cls}.new(#{params.map { |n| pp[2][n] || n }.join(", ")})")
      end
      # Inherited methods take the annotation from the defining class (third column of the table).
      owner = cls
      if r[2] != r[5]
        owner = hier["names"][r[2]]
        if owner.nil?
          warnings.push("#{cls}##{name}: skipped, since the class defining this inherited method is unknown")
          return ""
        end
      end
      d = defs[owner + "#" + name]
      if d.nil?
        warnings.push("#{cls}##{name}: skipped, since methods not defined with def (attr_* etc.) cannot be exported yet")
        return ""
      end
      sig = Rbs.annotation_at(d.file, d.line, config.root)
      if sig.nil?
        errors.push("#{cls}##{name}: missing inline RBS annotation (spinel infers `#: #{d.signature}`; make it private if it should not be exported)")
        return ""
      end
      fname = Names.snake(cls) + "__" + Names.meth_ident(name)
      pp = proc_parts(config, fname, ["self_"] + d.params, [cls] + sig.params, "#{cls}##{name}", errors, ffi)
      return "" if pp.nil?
      call = "self_.#{name}(#{d.params.map { |n| pp[2][n] || n }.join(", ")})"
      b = block_parts(config, "#{cls}##{name}", fname, pp[0], pp[1], call, sig, takes_block, errors, warnings, ffi)
      return "" if b.nil?
      call = b[2]
      call = "(#{call}; nil)" if Types.base(sig.ret) == "void"
      fn = FacadeFn.new(cls, name, "method", fname, sig.location, sig.block, pp[3])
      pr = proc_ret(config, fn, sig, call, "#{cls}##{name}", errors, ffi, fns)
      return "" if pr.nil?
      fns.push(fn)
      fn_source(fn, cls, b[0], b[1], pr[1], pr[0])
    end

    # Facade params and call depending on whether the method takes a block: [names, RBS, call], or nil to skip.
    def self.block_parts(config, label, fname, names, rbs, call, sig, takes_block, errors, warnings, ffi)
      if takes_block && sig.block.nil?
        warnings.push("#{label}: skipped for now (a method that takes a block can be exported by writing the block type in the annotation: `#: (...) { (T) -> U } -> R`)")
        return nil
      end
      if !takes_block && !sig.block.nil?
        errors.push("#{label}: the annotation has a block type, but the method takes no block (no yield or &block)")
        return nil
      end
      return [names, rbs, call] if sig.block.nil?
      block_call(config, fname, names, rbs, call, sig.block, label, errors, ffi)
    end

    # Proc-returning method: stores the Proc in SpinbindProcs and returns its index (Integer; 0 for nil),
    # and adds <fn>__call / <fn>__drop facade functions to call / release it.
    # Returns [call, facade return RBS] (unchanged if no Proc is returned), or nil on error.
    def self.proc_ret(config, fn, sig, call, label, errors, ffi, fns)
      t = sig.ret
      return [call, t] unless Rbs.proc_type?(t)
      psig = Rbs.proc_sig(t, label)
      unless psig.block.nil?
        errors.push("#{label}: Proc types that take a block cannot be returned yet")
        return nil
      end
      nullable = Rbs.nullable_proc?(t)
      id = fn.name
      ffi["registry"].push("  @p_#{id} = {}\n" \
                           "  def self.put_#{id}(pr) = (k = (@next || 0) + 1; @next = k; @p_#{id}[k] = pr; k)\n" \
                           "  def self.get_#{id}(k) = @p_#{id}[k]\n" \
                           "  def self.drop_#{id}(k) = (@p_#{id}.delete(k); nil)\n")
      put = "#{PROCS_MODULE}.put_#{id}"
      call2 = nullable ? "(spb_r = #{call}; spb_r.nil? ? 0 : #{put}(spb_r))" : "#{put}(#{call})"
      fn.ret_proc = [psig, nullable]
      args = psig.params.each_index.map { |i| "a#{i}" }
      ccall = "#{PROCS_MODULE}.get_#{id}(id).call(#{args.join(", ")})"
      ccall = "(#{ccall}; nil)" if Types.base(psig.ret) == "void"
      cfn = FacadeFn.new(fn.cls, fn.rmeth, "proc_call", id + "__call", sig.location)
      cfn.proc_of = fn.role
      dfn = FacadeFn.new(fn.cls, fn.rmeth, "proc_drop", id + "__drop", sig.location)
      dfn.proc_of = fn.role
      fns.push(cfn, dfn)
      ffi["procfns"].push(fn_source(cfn, fn.cls, ["id"] + args, ["Integer"] + psig.params, psig.ret, ccall),
                          fn_source(dfn, fn.cls, ["id"], ["Integer"], "void", "#{PROCS_MODULE}.drop_#{id}(id)"))
      [call2, "Integer"]
    end

    def self.fn_source(fn, cls, names, rbs_params, rbs_ret, call)
      ret = rbs_ret
      "  #: (#{rbs_params.join(", ")}) -> #{ret}\n" \
        "  def self.#{fn.name}(#{names.join(", ")}) = #{call}\n"
    end

    # Reads the method table from `spinel --ext-class <cls> -c`.
    # Rows: [name, arity, defining class id, singleton?, takes block?, this class id].
    # nil if spinel fails (e.g. class not found).
    def self.method_rows(config, tc, flags, scratch, cls, hier)
      out = File.join(scratch, "classes_" + cls + ".c")
      cmd = Util.shq(tc.spinel) + " " + flags + " " + Util.shq(config.entry_path) +
            " -c --no-line-map --force --ext-init spb_discover --ext-class " + Util.shq(cls) +
            " -o " + Util.shq(out) + " > /dev/null"
      # spinel's errors are hidden; the caller reports the class by name.
      return nil unless Util.run(cmd + " 2> /dev/null", false)
      text = File.read(out)
      rows = []
      own = -1
      text.split("\n").each do |line|
        l = line.strip
        tab = "static const sp_ext_method sp_extm_tab_"
        if l.start_with?(tab)
          own = l[tab.length, l.length - tab.length].to_i
          next
        end
        next unless l.start_with?("{ (&(\"\\xff\" \"")
        q = l.index("\")[1]), ")
        next if q.nil?
        name = l[13, q - 13]
        cols = l[q + 8, l.length - q - 8].split(",").map { |x| x.strip }
        # cols: arity, defining class, singleton?, thunk, block? }
        rows.push([name, cols[0].to_i, cols[1].to_i, cols[2] == "1", cols[4].to_s.start_with?("1"), own])
      end
      raise Error, "cannot read the method table of class #{cls} (spinel's output format may have changed)" if own < 0
      read_hierarchy(text, hier)
      rows
    end

    # Reads class id -> name and class id -> superclass id from the generated C's sp_class_to_s
    # (`case 1:return SPL("Dog");`) and sp_class_superclass (`case 1: return ((sp_Class){0});`). User classes have ids >= 0.
    def self.read_hierarchy(text, hier)
      in_super = false
      text.split("\n").each do |line|
        if line.include?("const char *sp_class_to_s(sp_Class c)")
          pos = 0
          while (i = line.index("case ", pos))
            colon = line.index(":return SPL(\"", i)
            break if colon.nil?
            id = line[i + 5, colon - i - 5].strip
            q = colon + 13
            e = line.index("\")", q)
            break if e.nil?
            hier["names"][id.to_i] = line[q, e - q] if digits?(id)
            pos = e
          end
        end
        in_super = true if line.include?("sp_Class sp_class_superclass(sp_Class c)")
        if in_super
          l = line.strip
          in_super = false if l == "}"
          if l.start_with?("case ") && l.include?(": return ((sp_Class){")
            colon = l.index(":")
            id = l[5, colon - 5].strip
            b = l.index("{", colon) + 1
            e = l.index("}", b)
            pid = l[b, e - b].strip
            hier["supers"][id.to_i] = pid.to_i if digits?(id) && (digits?(pid) || (pid.start_with?("-") && digits?(pid[1, pid.length - 1])))
          end
        end
      end
    end

    def self.digits?(s)
      return false if s.empty?
      s.each_char { |c| return false unless c >= "0" && c <= "9" }
      true
    end

    # Collects method definitions of candidate classes from `--emit-types --ext-class` ("Cls#meth" => DefInfo).
    def self.instance_defs(config, tc, flags, scratch)
      out = File.join(scratch, "classes_types.json")
      # Keep module functions (entries) via --ext-entry too, to check their annotations for blocks.
      cmd = Util.shq(tc.spinel) + " " + flags + " " + Util.shq(config.entry_path) + " --emit-types --ext-init spb_discover"
      cmd += " --ext-class " + Util.shq(config.classes.join(",")) unless config.classes.empty?
      cmd += " --ext-entry " + Util.shq(config.entries.join(",")) unless config.entries.empty?
      cmd += " -o " + Util.shq(out) + " > /dev/null 2> /dev/null"
      raise Error, "spinel --emit-types (class analysis) failed" unless Util.run(cmd, false)
      types = JSON.parse(File.read(out))["types"]
      found = {}
      i = 0
      while i < types.length
        t = types[i]
        # Unexported superclasses are included so inherited methods get annotations from their owner.
        # Keys: "Cls#meth" for instance methods, "Cls.meth" for class methods.
        if t["kind"] == "DefNode" && t["owner"].to_s != ""
          sig = Rbs.parse_sig(t["signature"].to_s, "spinel inference")
          # Parameter records follow the DefNode, one per param.
          params = []
          j = i + 1
          while j < types.length && params.length < sig.params.length
            params.push(types[j]["name"].to_s) if types[j]["kind"].to_s.end_with?("ParameterNode")
            j += 1
          end
          file = t["file"].to_s
          file = File.expand_path(file, config.root) unless file.start_with?("/")
          sep = t["singleton"] == true ? "." : "#"
          found[t["owner"].to_s + sep + t["name"].to_s] = DefInfo.new(file, t["line"].to_i, t["signature"].to_s, params)
        end
        i += 1
      end
      found
    end
  end
end
