# Matches RBS types against the contract header's C types and builds the IR.
# Unsupported types and RBS/compiled mismatches are reported with the method name.
module Spinbind
  module Types
    SCALARS = { "Integer" => "int", "Float" => "float", "bool" => "bool", "String" => "str" }
    ELEMS = { "Integer" => "int", "Float" => "float", "String" => "str" }
    HASHES = {
      "String,Integer" => "str_int_hash", "String,String" => "str_str_hash",
      "Integer,Integer" => "int_int_hash", "Integer,String" => "int_str_hash"
    }
    CTYPES = {
      "int" => "sp_int", "float" => "sp_float", "bool" => "sp_bool", "str" => "sp_String*",
      "void" => "void",
      "int_array" => "sp_IntArray*", "float_array" => "sp_FloatArray*", "str_array" => "sp_StrArray*",
      "str_int_hash" => "sp_StrIntHash*", "str_str_hash" => "sp_StrStrHash*",
      "int_int_hash" => "sp_IntIntHash*", "int_str_hash" => "sp_IntStrHash*"
    }
    SUPPORTED = "Integer, Float, bool, String, their `?`, Array[Integer|Float|String|class in classes], Hash[String|Integer, class in classes], " \
                "Hash[String, Integer|String], Hash[Integer, Integer|String]"

    # RBS type -> [kind, nullable, class_name], or nil if unsupported.
    # classes is [spinbind] classes (classes whose instances may cross the boundary).
    def self.kind_of(rbs, classes)
      t = rbs.strip
      nullable = false
      if t.end_with?("?")
        nullable = true
        t = t[0, t.length - 1].strip
      end
      return ["void", false, ""] if t == "void" && !nullable
      k = SCALARS[t]
      return [k, nullable, ""] unless k.nil?
      return ["obj", nullable, t] if classes.include?(t)
      if t.start_with?("Array[") && t.end_with?("]")
        inner = t[6, t.length - 7].strip
        e = ELEMS[inner]
        return [e + "_array", nullable, ""] unless e.nil?
        # Array of exported class instances (elements cannot be nil).
        return ["obj_array", nullable, inner] if classes.include?(inner)
      end
      if t.start_with?("Hash[") && t.end_with?("]")
        parts = Rbs.split_top(t[5, t.length - 6]).map { |x| x.strip }
        h = HASHES[parts.join(",")]
        return [h, nullable, ""] unless h.nil?
        # Hash of exported class instances (String keys: sp_StrPolyHash; Integer keys: sp_PolyPolyHash with boxed keys).
        if parts.length == 2 && classes.include?(parts[1])
          return ["str_obj_hash", nullable, parts[1]] if parts[0] == "String"
          return ["int_obj_hash", nullable, parts[1]] if parts[0] == "Integer"
        end
      end
      nil
    end

    # Nilable value types (Integer / Float) use dedicated structs.
    def self.expected_ctype(kind, nullable)
      return "sp_oint" if kind == "int" && nullable
      return "sp_ofloat" if kind == "float" && nullable
      CTYPES[kind]
    end

    def self.make_ty(rbs, ctype, what, classes)
      k = kind_of(rbs, classes)
      if k.nil?
        b = base(rbs)
        if b.length > 0 && b[0] >= "A" && b[0] <= "Z" && !b.include?("[")
          raise Error, "#{what}: add `#{b}` to [spinbind] classes to pass instances of class `#{b}`"
        end
        raise Error, "#{what}: type `#{rbs}` cannot be exported (supported: #{SUPPORTED}, classes in [spinbind] classes)"
      end
      if k[0] == "bool" && k[1]
        raise Error, "#{what}: `bool?` cannot be exported"
      end
      if k[0] == "obj"
        if ctype == "sp_" + k[2]
          raise Error, "#{what}: instances of class #{k[2]} cannot be passed because spinel made it a value type (a struct passed by value)" \
                       " (Spinel may turn small immutable classes into value types)"
        end
        if ctype != "sp_" + k[2] + "*"
          raise Error, "#{what}: RBS says `#{rbs}`, but spinel compiled it as `#{ctype}`"
        end
        return Ty.new("obj", k[1], rbs, ctype, k[2])
      end
      if k[0] == "int_obj_hash"
        # spinel uses sp_PolyPolyHash (boxed keys and values); key and value types are checked at the boundary.
        if ctype != "sp_PolyPolyHash*"
          raise Error, "#{what}: RBS says `#{rbs}`, but spinel compiled it as `#{ctype}`"
        end
        return Ty.new("int_obj_hash", k[1], rbs, ctype, k[2])
      end
      if k[0] == "str_obj_hash"
        # spinel uses sp_StrPolyHash (untyped values); the value class comes from RBS and is checked at the boundary.
        if ctype != "sp_StrPolyHash*"
          raise Error, "#{what}: RBS says `#{rbs}`, but spinel compiled it as `#{ctype}`"
        end
        return Ty.new("str_obj_hash", k[1], rbs, ctype, k[2])
      end
      if k[0] == "obj_array"
        # spinel represents object arrays as sp_PtrArray. Arrays mixing related classes, or returned
        # as nilable, become sp_PolyArray (boxed elements). A nilable array is boxed as a whole
        # (sp_RbVal holding sp_PtrArray / sp_PolyArray or nil); spinel also widens a non-nilable
        # param this way if some caller passes a nilable value. The element class comes from RBS.
        if ctype != "sp_PtrArray*" && ctype != "sp_PolyArray*" && ctype != "sp_RbVal"
          raise Error, "#{what}: RBS says `#{rbs}`, but spinel compiled it as `#{ctype}`"
        end
        return Ty.new("obj_array", k[1], rbs, ctype, k[2])
      end
      exp = expected_ctype(k[0], k[1])
      if exp != ctype
        hint = ctype == "sp_RbVal" ? " (it is boxed; check that the method does not mix types)" : ""
        raise Error, "#{what}: RBS says `#{rbs}`, but spinel compiled it as `#{ctype}`#{hint}"
      end
      Ty.new(k[0], k[1], rbs, ctype)
    end

    # Block param and return types (limited to what the facade can pass); ctype is unused.
    def self.block_tys(block, label, classes)
      ps = block.params.map do |r|
        k = kind_of(r, classes)
        raise Error, "#{label}: block argument type `#{r}` cannot be passed" if k.nil?
        Ty.new(k[0], k[1], r, "", k[2])
      end
      rk = base(block.ret) == "void" ? ["void", false, ""] : kind_of(block.ret, classes)
      raise Error, "#{label}: block return type `#{block.ret}` cannot be passed" if rk.nil?
      BlockSig.new(ps, Ty.new(rk[0], rk[1], block.ret, "", rk[2]))
    end

    # Normalizes an RBS type for comparison (drops spaces and trailing ?; nil equals void).
    def self.base(rbs)
      t = rbs.gsub(" ", "")
      t = t[0, t.length - 1] if t.end_with?("?")
      t == "nil" ? "void" : t
    end

    # Whether the annotation matches spinel's inference, ignoring nilability.
    def self.same_shape?(sig, inferred, classes = [])
      return false if sig.params.length != inferred.params.length
      return false unless same_type?(sig.ret, inferred.ret, classes)
      sig.params.each_with_index do |p, i|
        return false unless same_type?(p, inferred.params[i], classes)
      end
      true
    end

    # spinel --emit-types prints arrays of exported classes (Array[Item]) as untyped. make_ty checks
    # the C type is sp_PtrArray, so an unapplied annotation still fails there.
    def self.same_type?(annotated, inferred, classes)
      return true if base(annotated) == base(inferred)
      k = kind_of(annotated, classes)
      return false if k.nil?
      # sp_PolyArray shows up as Array[untyped].
      return base(inferred) == "untyped" || base(inferred) == "Array[untyped]" if k[0] == "obj_array"
      # Hash[String, Item] shows up as Hash[String, untyped].
      return base(inferred) == "Hash[String,untyped]" if k[0] == "str_obj_hash"
      # Hash[Integer, Item] shows up as Hash[untyped, untyped].
      return base(inferred) == "Hash[untyped,untyped]" if k[0] == "int_obj_hash"
      false
    end

    # Builds the IR from config, contract header and --emit-types definitions.
    # names: exported "Mod.meth" (facade functions included); fns: facade function mapping.
    def self.build(config, funcs, defs, init_func, names, fns)
      entries = []
      errors = []
      names.each do |name|
        # Facade-internal functions (called only by the shim) stay out of the IR.
        next if name.start_with?(Facade::SLOT_MODULE + ".") || name.start_with?(Facade::POOL_MODULE + ".")
        fn = fns.find { |x| x.entry == name }
        label = name
        unless fn.nil?
          label = fn.cls + ".new" if fn.role == "ctor"
          label = fn.cls + "#" + fn.rmeth if fn.role == "method"
          label = fn.cls + "." + fn.rmeth if fn.role == "cmethod"
          label = "Proc returned by #{fn.cls}#{fn.proc_of == "method" ? "#" : "."}#{fn.rmeth}" if fn.role == "proc_call" || fn.role == "proc_drop"
        end
        dot = name.index(".")
        mod = name[0, dot]
        meth = name[dot + 1, name.length - dot - 1]
        cname = Contract.c_func_name(mod, meth)
        f = funcs[cname]
        if f.nil?
          errors.push("#{label}: #{cname} is missing from the contract header")
          next
        end
        d = defs[name]
        if d.nil?
          errors.push("#{label}: no definition found in spinel's type information")
          next
        end
        begin
          sig = Rbs.annotation_at(d.file, d.line, config.root)
          inferred = Rbs.parse_sig(d.signature, "spinel inference")
          if sig.nil?
            errors.push("#{label}: missing inline RBS annotation (spinel infers `#: #{d.signature}`; write it right before the def, adding `?` if it can return nil)")
            next
          end
          if sig.params.length != f.params.length
            errors.push("#{label} (#{sig.location}): RBS has #{sig.params.length} arguments, but the method has #{f.params.length}")
            next
          end
          unless same_shape?(sig, inferred, config.classes)
            errors.push("#{label} (#{sig.location}): spinel did not apply the RBS annotation (it inferred `#{d.signature}`)")
            next
          end
          params = []
          procs = fn.nil? ? {} : fn.procs
          i = 0
          while i < f.params.length
            cp = f.params[i]
            pname = cp[1].start_with?("lv_") ? cp[1][3, cp[1].length - 3] : cp[1]
            # Proc param: fold the facade's spb_<name>_fp / _ctx / _rel into one param.
            pn = pname.start_with?("spb_") && pname.end_with?("_fp") ? pname[4, pname.length - 7] : ""
            if pn != "" && procs.key?(pn)
              psig, nullable = procs[pn]
              rbs = "^(#{psig.params.join(", ")}) -> #{psig.ret}"
              rbs = "(#{rbs})?" if nullable
              params.push(Param.new(pn, Ty.new("proc", nullable, rbs, "", "",
                                               block_tys(psig, "argument #{pn} of #{label}", config.classes))))
              i += 3
              next
            end
            params.push(Param.new(pname, make_ty(sig.params[i], cp[0], "argument #{pname} of #{label}", config.classes)))
            i += 1
          end
          # Generated code reserves names starting with spb (spb_out, spbOut, ...).
          # The trailing spb_blk_fp / spb_blk_ctx of block-taking functions come from the facade.
          has_block = !fn.nil? && !fn.block.nil?
          params.each_with_index do |p, i|
            next if has_block && i >= params.length - 2
            if p.name.start_with?("spb")
              raise Error, "argument #{p.name} of #{label}: argument names starting with spb are reserved for spinbind internals (rename it)"
            end
          end
          ret = make_ty(sig.ret, f.ret, "return value of #{label}", config.classes)
          # Proc-returning method: the facade returns the Proc table index (Integer; 0 for nil).
          if !fn.nil? && !fn.ret_proc.nil?
            psig, nullable = fn.ret_proc
            rbs = "^(#{psig.params.join(", ")}) -> #{psig.ret}"
            rbs = "(#{rbs})?" if nullable
            ret = Ty.new("proc", nullable, rbs, ret.ctype, "", block_tys(psig, "return value of #{label}", config.classes))
          end
          params.each do |p|
            raise Error, "argument #{p.name} of #{label}: void cannot be an argument type" if p.ty.void?
          end
          block = has_block ? block_tys(fn.block, label, config.classes) : nil
          if fn.nil?
            entries.push(Entry.new(mod, meth, cname, params, ret, sig.location))
          elsif fn.role == "proc_call" || fn.role == "proc_drop"
            # Call / release a returned Proc; cls and rmeth are those of the returning method.
            e = Entry.new(fn.cls, fn.rmeth, cname, params, ret, fn.location, fn.role, fn.cls, fn.rmeth)
            e.proc_of = fn.proc_of
            entries.push(e)
          elsif fn.role == "fn"
            # Block-taking module function, named after the original module and function (cls holds the module).
            entries.push(Entry.new(fn.cls, fn.rmeth, cname, params, ret, fn.location, "fn", "", fn.rmeth, block))
          else
            entries.push(Entry.new(mod, meth, cname, params, ret, fn.location, fn.role, fn.cls, fn.rmeth, block))
          end
        rescue Error => e
          errors.push(e.message)
        end
      end
      raise Error, "some methods cannot be exported:\n  " + errors.join("\n  ") unless errors.empty?
      Model.new(init_func, init_func + "_try", entries, config.classes)
    end
  end
end
