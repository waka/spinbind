# 生成する名前の衝突を、コードを生成する前にまとめて調べる。
# 衝突したまま生成すると、利用側のビルドが分かりにくいエラーで失敗する（C の関数の重複、
# 生成物の内部の名前とぶつかる型名、変換後に同じ名前になるメソッドなど）。
module Spinbind
  module NameCheck
    # Rust: クレート直下に生成物が置く名前（型の名前空間）
    RUST_ROOT_MODULES = ["ffi", "fmt"]
    RUST_ROOT_TYPES = ["Error", "Result", "Borrow", "StrList", "StrIntMap", "StrStrMap", "IntIntMap", "IntStrMap", "BlockCtx"]
    # Rust: クラスの構造体に生成物が置くメソッド
    RUST_CLASS_MEMBERS = ["new", "same_object", "spb_from_handle", "spb_handle", "is", "downcast"]
    # C#: 名前空間に生成物が置く型
    CS_TYPES = ["Native", "Interop", "SpbHandle", "ArgBuffer", "SpinelException", "SpbBytes", "SpbList", "SpbError", "BlockState", "ProcState"]
    # C#: クラスに生成物が置くメンバー
    CS_CLASS_MEMBERS = ["Dispose", "SameObject", "Spb", "SpbNew", "SpbWrap"]
    # Swift: モジュールに生成物が置く型
    SWIFT_TYPES = ["SpinelError", "SpbArgs", "SpbBlockState", "SpbProcBox"]
    # Swift: クラスに生成物が置くメンバー
    SWIFT_CLASS_MEMBERS = ["sameObject", "spbHandle", "spbNew"]
    # Kotlin: パッケージに生成物が置く型と関数
    KOTLIN_TYPES = ["SpinelException", "SpbNative", "SpbMark", "SpbRuntime", "SpbCell", "SpbFail", "Runtime", "Callbacks", "Procs"]
    # Kotlin: クラスに生成物が置くメンバー（companion の spbNew を含む）
    KOTLIN_CLASS_MEMBERS = ["close", "sameObject", "spbHandle", "spbNew", "equals", "hashCode", "toString"]
    # Ruby: 名前空間のモジュールに生成物が置く定数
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
      raise Error, "生成する名前が衝突します:\n  " + errors.join("\n  ") unless errors.empty?
    end

    def self.label(e)
      return e.cls + ".new" if e.role == "ctor"
      return e.cls + "#" + e.rmeth if e.role == "method"
      return e.cls + "." + e.rmeth if e.role == "cmethod"
      e.mod + "." + e.meth
    end

    # names: [[生成する名前, Ruby 側の名前], ...] の中で、同じ名前になるものを報告する
    def self.dups(names, where, errors)
      seen = {}
      names.each do |pair|
        n = pair[0]
        if seen.key?(n)
          errors.push("#{where}: #{seen[n]} と #{pair[1]} がどちらも `#{n}` になります")
        else
          seen[n] = pair[1]
        end
      end
    end

    # メソッドが返す Proc を包む型（Rust はクレート直下、C# は名前空間。どちらも同じ名前）。
    # 公開クラス・モジュール・生成物の型と、ほかの Proc の型とぶつからないか
    def self.proc_types(model, errors)
      ps = model.entries.select { |e| e.ret.proc? }
      dups(ps.map { |e| [Names.proc_struct(e), label(e)] }, "返す Proc の型名", errors)
      taken = model.classes + model.functions.map { |e| e.mod }.uniq + RUST_ROOT_TYPES + CS_TYPES + SWIFT_TYPES + RUBY_CONSTS + KOTLIN_TYPES
      ps.each do |e|
        n = Names.proc_struct(e)
        errors.push("#{label(e)}: 返す Proc の型名 `#{n}` が、クラス・モジュール・生成物の型の名前とぶつかります") if taken.include?(n)
      end
    end

    # C の関数名（spb_<lib>_<module>_<method>）。Foo.bar_baz と FooBar.baz などが同じになりうる
    def self.shim_names(config, model, errors)
      dups(model.entries.map { |e| [Names.shim_func(config.lib_name, e), label(e)] }, "C の関数名", errors)
    end

    def self.rust(model, errors)
      mods = model.functions.map { |e| e.mod }.uniq
      dups(mods.map { |m| [Generator::Rust.ident(Names.snake(m)), m] }, "Rust のモジュール名", errors)
      mods.each do |m|
        rm = Generator::Rust.ident(Names.snake(m))
        errors.push("#{m}: Rust のモジュール名 `#{rm}` は生成物が使う名前です（別のモジュール名にしてください）") if RUST_ROOT_MODULES.include?(rm)
        fns = model.functions.select { |e| e.mod == m }
        dups(fns.map { |e| [Generator::Rust.fn_name(e.meth), label(e)] }, "Rust の #{rm} モジュール", errors)
      end
      model.classes.each do |c|
        errors.push("#{c}: Rust の型名 `#{c}` は生成物が使う名前です（別のクラス名にしてください）") if RUST_ROOT_TYPES.include?(c)
        # インスタンスメソッドとクラスメソッドは同じ impl に並ぶ
        ms = model.members(c).select { |e| e.role == "method" || e.role == "cmethod" }
        ms.each do |e|
          n = Generator::Rust.fn_name(e.rmeth)
          errors.push("#{label(e)}: Rust のメソッド名 `#{n}` は生成物が使う名前です") if RUST_CLASS_MEMBERS.include?(n)
        end
        dups(ms.map { |e| [Generator::Rust.fn_name(e.rmeth), label(e)] }, "Rust の #{c}", errors)
      end
    end

    def self.csharp(model, errors)
      mods = model.functions.map { |e| e.mod }.uniq
      # モジュール（static class）とクラスは、どちらも名前空間直下の型と <名前>.g.cs になる
      dups((mods + model.classes).map { |t| [t, t] }, "C# の型名", errors)
      (mods + model.classes).each do |t|
        errors.push("#{t}: C# の型名 `#{t}` は生成物が使う名前です（別の名前にしてください）") if CS_TYPES.include?(t)
      end
      mods.each do |m|
        fns = model.functions.select { |e| e.mod == m }
        fns.each do |e|
          n = Generator::Csharp.method_name(e.meth)
          errors.push("#{label(e)}: C# のメソッド名 `#{n}` が型名と同じです") if n == m
        end
        dups(fns.map { |e| [Generator::Csharp.method_name(e.meth), label(e)] }, "C# の #{m}", errors)
      end
      model.classes.each do |c|
        # インスタンスメソッドとクラスメソッドは同じクラスに並ぶ
        ms = model.members(c).select { |e| e.role == "method" || e.role == "cmethod" }
        ms.each do |e|
          n = Generator::Csharp.method_name(e.rmeth)
          errors.push("#{label(e)}: C# のメソッド名 `#{n}` は生成物が使う名前です") if CS_CLASS_MEMBERS.include?(n)
          errors.push("#{label(e)}: C# のメソッド名 `#{n}` が型名と同じです") if n == c
        end
        dups(ms.map { |e| [Generator::Csharp.method_name(e.rmeth), label(e)] }, "C# の #{c}", errors)
      end
    end

    def self.swift(config, model, errors)
      mods = model.functions.map { |e| e.mod }.uniq
      # モジュール（enum）とクラスは、どちらも Swift のモジュール直下の型になる
      dups((mods + model.classes).map { |t| [t, t] }, "Swift の型名", errors)
      (mods + model.classes).each do |t|
        errors.push("#{t}: Swift の型名 `#{t}` は生成物が使う名前です（別の名前にしてください）") if SWIFT_TYPES.include?(t)
        if t == config.swift_module
          $stderr.puts "spinbind: 警告: Swift のモジュール名 #{t} と同じ名前の型 #{t} があります。利用側で #{t}.Xxx がモジュールを指せなくなるので、[spinbind.swift] module の変更をおすすめします"
        end
      end
      mods.each do |m|
        fns = model.functions.select { |e| e.mod == m }
        dups(fns.map { |e| [Generator::Swift.func_name(e.meth), label(e)] }, "Swift の #{m}", errors)
      end
      model.classes.each do |c|
        # インスタンスメソッドとクラスメソッドは同じクラスに並ぶ（同じ名前でも引数が違えば Swift では書けるが、
        # Ruby の名前が違うのに同じ名前になるのは分かりにくいので止める）
        ms = model.members(c).select { |e| e.role == "method" || e.role == "cmethod" }
        ms.each do |e|
          n = Generator::Swift.func_name(e.rmeth)
          errors.push("#{label(e)}: Swift のメソッド名 `#{n}` は生成物が使う名前です") if SWIFT_CLASS_MEMBERS.include?(n)
        end
        dups(ms.map { |e| [Generator::Swift.func_name(e.rmeth) + (e.role == "cmethod" ? " (class)" : ""), label(e)] }, "Swift の #{c}", errors)
      end
    end

    # Kotlin: モジュール（object）とクラスはパッケージ直下の型、ファイル名（<名前>.kt）にもなる
    def self.kotlin(model, errors)
      mods = model.functions.map { |e| e.mod }.uniq
      dups((mods + model.classes).map { |t| [t, t] }, "Kotlin の型名", errors)
      (mods + model.classes).each do |t|
        errors.push("#{t}: Kotlin の型名 `#{t}` は生成物が使う名前です（別の名前にしてください）") if KOTLIN_TYPES.include?(t)
      end
      mods.each do |m|
        fns = model.functions.select { |e| e.mod == m }
        dups(fns.map { |e| [Generator::Kotlin.func_name(e.meth), label(e)] }, "Kotlin の #{m}", errors)
      end
      model.classes.each do |c|
        ms = model.members(c).select { |e| e.role == "method" || e.role == "cmethod" }
        ms.each do |e|
          n = Generator::Kotlin.func_name(e.rmeth)
          errors.push("#{label(e)}: Kotlin のメソッド名 `#{n}` は生成物が使う名前です") if KOTLIN_CLASS_MEMBERS.include?(n)
        end
        dups(ms.map { |e| [Generator::Kotlin.func_name(e.rmeth) + (e.role == "cmethod" ? " (companion)" : ""), label(e)] }, "Kotlin の #{c}", errors)
      end
    end

    # Ruby: 名前はコアと同じなので、生成物が名前空間に置く定数とぶつからないかだけを見る
    def self.ruby(config, model, errors)
      (model.classes + model.functions.map { |e| e.mod }.uniq).each do |c|
        if RUBY_CONSTS.include?(c)
          errors.push("#{c}: Ruby の #{config.ruby_module}::#{c} は生成物が使う名前です（別の名前にするか、targets から ruby を外してください）")
        end
      end
    end
  end
end
