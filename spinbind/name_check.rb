# Checks generated names for collisions before generating anything. Otherwise the consumer's
# build fails with obscure errors (duplicate C functions, type names clashing with generated
# internals, methods that map to the same name, etc.).
module Spinbind
  module NameCheck
    # Rust: names the generated code puts at the crate root (type namespace).
    RUST_ROOT_MODULES = ["ffi", "fmt"]
    RUST_ROOT_TYPES = ["Error", "Result", "Borrow", "StrList", "StrIntMap", "StrStrMap", "IntIntMap", "IntStrMap", "BlockCtx"]
    # Rust: methods the generated code puts on class structs.
    RUST_CLASS_MEMBERS = ["new", "same_object", "spb_from_handle", "spb_handle", "is", "downcast"]
    # C#: types the generated code puts in the namespace.
    CS_TYPES = ["Native", "Interop", "SpbHandle", "ArgBuffer", "SpinelException", "SpbBytes", "SpbList", "SpbError", "BlockState", "ProcState"]
    # C#: members the generated code puts on classes.
    CS_CLASS_MEMBERS = ["Dispose", "SameObject", "Spb", "SpbNew", "SpbWrap"]
    # Swift: types the generated code puts in the module.
    SWIFT_TYPES = ["SpinelError", "SpbArgs", "SpbBlockState", "SpbProcBox"]
    # Swift: members the generated code puts on classes.
    SWIFT_CLASS_MEMBERS = ["sameObject", "spbHandle", "spbNew"]
    # Kotlin: types and functions the generated code puts in the package.
    KOTLIN_TYPES = ["SpinelException", "SpbNative", "SpbMark", "SpbRuntime", "SpbCell", "SpbFail", "Runtime", "Callbacks", "Procs"]
    # Kotlin: members the generated code puts on classes (including companion spbNew).
    KOTLIN_CLASS_MEMBERS = ["close", "sameObject", "spbHandle", "spbNew", "equals", "hashCode", "toString"]
    # Ruby: constants the generated code puts in the namespace module.
    RUBY_CONSTS = ["SpinelError", "Native", "Spb"]

    def self.check(config, model)
      errors = []
      shim_names(config, model, errors)
      proc_types(model, errors)
      rust(model, errors) if config.targets.include?("rust")
      csharp(model, errors) if config.targets.include?("csharp")
      swift(config, model, errors) if config.targets.include?("swift")
      ruby(config, model, errors) if config.targets.include?("ruby")
      kotlin(model, errors) if config.targets.include?("kotlin")
      raise Error, "generated names collide:\n  " + errors.join("\n  ") unless errors.empty?
    end

    def self.label(e)
      return e.cls + ".new" if e.role == "ctor"
      return e.cls + "#" + e.rmeth if e.role == "method"
      return e.cls + "." + e.rmeth if e.role == "cmethod"
      e.mod + "." + e.meth
    end

    # Reports entries of names ([[generated_name, ruby_name], ...]) that map to the same name.
    def self.dups(names, where, errors)
      seen = {}
      names.each do |pair|
        n = pair[0]
        if seen.key?(n)
          errors.push("#{where}: #{seen[n]} and #{pair[1]} both become `#{n}`")
        else
          seen[n] = pair[1]
        end
      end
    end

    # Proc wrapper types (Rust crate root / C# namespace, same name in both) must not clash with
    # exported classes, modules, generated types or each other.
    def self.proc_types(model, errors)
      ps = model.entries.select { |e| e.ret.proc? }
      dups(ps.map { |e| [Names.proc_struct(e), label(e)] }, "returned Proc type names", errors)
      taken = model.classes + model.functions.map { |e| e.mod }.uniq + RUST_ROOT_TYPES + CS_TYPES + SWIFT_TYPES + RUBY_CONSTS + KOTLIN_TYPES
      ps.each do |e|
        n = Names.proc_struct(e)
        errors.push("#{label(e)}: returned Proc type name `#{n}` collides with a class, module or generated type name") if taken.include?(n)
      end
    end

    # C function names (spb_<lib>_<module>_<method>): Foo.bar_baz and FooBar.baz can collide.
    def self.shim_names(config, model, errors)
      dups(model.entries.map { |e| [Names.shim_func(config.lib_name, e), label(e)] }, "C function names", errors)
    end

    def self.rust(model, errors)
      mods = model.functions.map { |e| e.mod }.uniq
      dups(mods.map { |m| [Generator::Rust.ident(Names.snake(m)), m] }, "Rust module names", errors)
      mods.each do |m|
        rm = Generator::Rust.ident(Names.snake(m))
        errors.push("#{m}: Rust module name `#{rm}` is used by the generated code (rename the module)") if RUST_ROOT_MODULES.include?(rm)
        fns = model.functions.select { |e| e.mod == m }
        dups(fns.map { |e| [Generator::Rust.fn_name(e.meth), label(e)] }, "Rust module #{rm}", errors)
      end
      model.classes.each do |c|
        errors.push("#{c}: Rust type name `#{c}` is used by the generated code (rename the class)") if RUST_ROOT_TYPES.include?(c)
        # Instance and class methods share one impl.
        ms = model.members(c).select { |e| e.role == "method" || e.role == "cmethod" }
        ms.each do |e|
          n = Generator::Rust.fn_name(e.rmeth)
          errors.push("#{label(e)}: Rust method name `#{n}` is used by the generated code") if RUST_CLASS_MEMBERS.include?(n)
        end
        dups(ms.map { |e| [Generator::Rust.fn_name(e.rmeth), label(e)] }, "Rust #{c}", errors)
      end
    end

    def self.csharp(model, errors)
      mods = model.functions.map { |e| e.mod }.uniq
      # Modules (static classes) and classes both become namespace-level types and <Name>.g.cs.
      dups((mods + model.classes).map { |t| [t, t] }, "C# type names", errors)
      (mods + model.classes).each do |t|
        errors.push("#{t}: C# type name `#{t}` is used by the generated code (rename it)") if CS_TYPES.include?(t)
      end
      mods.each do |m|
        fns = model.functions.select { |e| e.mod == m }
        fns.each do |e|
          n = Generator::Csharp.method_name(e.meth)
          errors.push("#{label(e)}: C# method name `#{n}` is the same as its type name") if n == m
        end
        dups(fns.map { |e| [Generator::Csharp.method_name(e.meth), label(e)] }, "C# #{m}", errors)
      end
      model.classes.each do |c|
        # Instance and class methods share one class.
        ms = model.members(c).select { |e| e.role == "method" || e.role == "cmethod" }
        ms.each do |e|
          n = Generator::Csharp.method_name(e.rmeth)
          errors.push("#{label(e)}: C# method name `#{n}` is used by the generated code") if CS_CLASS_MEMBERS.include?(n)
          errors.push("#{label(e)}: C# method name `#{n}` is the same as its type name") if n == c
        end
        dups(ms.map { |e| [Generator::Csharp.method_name(e.rmeth), label(e)] }, "C# #{c}", errors)
      end
    end

    def self.swift(config, model, errors)
      mods = model.functions.map { |e| e.mod }.uniq
      # Modules (enums) and classes both become module-level Swift types.
      dups((mods + model.classes).map { |t| [t, t] }, "Swift type names", errors)
      (mods + model.classes).each do |t|
        errors.push("#{t}: Swift type name `#{t}` is used by the generated code (rename it)") if SWIFT_TYPES.include?(t)
        if t == config.swift_module
          $stderr.puts "spinbind: warning: type #{t} has the same name as the Swift module #{t}, so #{t}.Xxx cannot refer to the module on the consumer side (consider changing [spinbind.swift] module)"
        end
      end
      mods.each do |m|
        fns = model.functions.select { |e| e.mod == m }
        dups(fns.map { |e| [Generator::Swift.func_name(e.meth), label(e)] }, "Swift #{m}", errors)
      end
      model.classes.each do |c|
        # Instance and class methods share one class. Swift allows overloading by params, but distinct
        # Ruby names mapping to one Swift name is confusing, so reject it.
        ms = model.members(c).select { |e| e.role == "method" || e.role == "cmethod" }
        ms.each do |e|
          n = Generator::Swift.func_name(e.rmeth)
          errors.push("#{label(e)}: Swift method name `#{n}` is used by the generated code") if SWIFT_CLASS_MEMBERS.include?(n)
        end
        dups(ms.map { |e| [Generator::Swift.func_name(e.rmeth) + (e.role == "cmethod" ? " (class)" : ""), label(e)] }, "Swift #{c}", errors)
      end
    end

    # Kotlin: modules (objects) and classes become package-level types and file names (<Name>.kt).
    def self.kotlin(model, errors)
      mods = model.functions.map { |e| e.mod }.uniq
      dups((mods + model.classes).map { |t| [t, t] }, "Kotlin type names", errors)
      (mods + model.classes).each do |t|
        errors.push("#{t}: Kotlin type name `#{t}` is used by the generated code (rename it)") if KOTLIN_TYPES.include?(t)
      end
      mods.each do |m|
        fns = model.functions.select { |e| e.mod == m }
        dups(fns.map { |e| [Generator::Kotlin.func_name(e.meth), label(e)] }, "Kotlin #{m}", errors)
      end
      model.classes.each do |c|
        ms = model.members(c).select { |e| e.role == "method" || e.role == "cmethod" }
        ms.each do |e|
          n = Generator::Kotlin.func_name(e.rmeth)
          errors.push("#{label(e)}: Kotlin method name `#{n}` is used by the generated code") if KOTLIN_CLASS_MEMBERS.include?(n)
        end
        dups(ms.map { |e| [Generator::Kotlin.func_name(e.rmeth) + (e.role == "cmethod" ? " (companion)" : ""), label(e)] }, "Kotlin #{c}", errors)
      end
    end

    # Ruby: names match the core, so only check against constants the generated code adds.
    def self.ruby(config, model, errors)
      (model.classes + model.functions.map { |e| e.mod }.uniq).each do |c|
        if RUBY_CONSTS.include?(c)
          errors.push("#{c}: Ruby #{config.ruby_module}::#{c} is used by the generated code (rename it, or remove ruby from targets)")
        end
      end
    end
  end
end
