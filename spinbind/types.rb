# RBS の型と契約ヘッダの C の型を突き合わせ、IR を組み立てる。
# 対応していない型や、RBS とコンパイル結果が食い違う場合はメソッド名付きでエラーにする。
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
    SUPPORTED = "Integer, Float, bool, String, それらの `?`、Array[Integer|Float|String|classes のクラス]、Hash[String|Integer, classes のクラス]、" \
                "Hash[String, Integer|String]、Hash[Integer, Integer|String]"

    # RBS の型表記を [kind, nullable, クラス名] にする。未対応なら nil。
    # classes は [spinbind] classes（インスタンスを受け渡せるクラス）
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
        # 公開クラスのインスタンスの配列（要素に nil は入れられない）
        return ["obj_array", nullable, inner] if classes.include?(inner)
      end
      if t.start_with?("Hash[") && t.end_with?("]")
        parts = Rbs.split_top(t[5, t.length - 6]).map { |x| x.strip }
        h = HASHES[parts.join(",")]
        return [h, nullable, ""] unless h.nil?
        # 値が公開クラスのインスタンスの Hash（String キーは sp_StrPolyHash、Integer キーはキーも boxed の sp_PolyPolyHash）
        if parts.length == 2 && classes.include?(parts[1])
          return ["str_obj_hash", nullable, parts[1]] if parts[0] == "String"
          return ["int_obj_hash", nullable, parts[1]] if parts[0] == "Integer"
        end
      end
      nil
    end

    # 値型（Integer / Float）の nil 許容は専用の構造体になる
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
          raise Error, "#{what}: クラス `#{b}` のインスタンスを受け渡すには、[spinbind] classes に `#{b}` を追加してください"
        end
        raise Error, "#{what}: 型 `#{rbs}` はエクスポートできません（対応: #{SUPPORTED}、[spinbind] classes のクラス）"
      end
      if k[0] == "bool" && k[1]
        raise Error, "#{what}: `bool?` はエクスポートできません"
      end
      if k[0] == "obj"
        if ctype == "sp_" + k[2]
          raise Error, "#{what}: クラス #{k[2]} は spinel が値型（構造体の値渡し）にしたため、インスタンスを受け渡せません" \
                       "（Spinel は不変で小さなクラスを値型にすることがあります）"
        end
        if ctype != "sp_" + k[2] + "*"
          raise Error, "#{what}: RBS は `#{rbs}` ですが、spinel のコンパイル結果は `#{ctype}` です"
        end
        return Ty.new("obj", k[1], rbs, ctype, k[2])
      end
      if k[0] == "int_obj_hash"
        # spinel はキーも値も boxed の Hash（sp_PolyPolyHash）にする。キーが整数で値が該当クラスかは境界で確かめる
        if ctype != "sp_PolyPolyHash*"
          raise Error, "#{what}: RBS は `#{rbs}` ですが、spinel のコンパイル結果は `#{ctype}` です"
        end
        return Ty.new("int_obj_hash", k[1], rbs, ctype, k[2])
      end
      if k[0] == "str_obj_hash"
        # spinel は値の型が決まらない Hash（sp_StrPolyHash）にする。値のクラスは RBS から取り、境界で確かめる
        if ctype != "sp_StrPolyHash*"
          raise Error, "#{what}: RBS は `#{rbs}` ですが、spinel のコンパイル結果は `#{ctype}` です"
        end
        return Ty.new("str_obj_hash", k[1], rbs, ctype, k[2])
      end
      if k[0] == "obj_array"
        # spinel はオブジェクトの配列をポインタの配列（sp_PtrArray）にする。継承関係のあるクラスの
        # インスタンスが混ざる配列や nil 許容の配列を返すときは、要素が boxed の配列（sp_PolyArray）になる。
        # nil になりうる値は配列ごと boxed（sp_RbVal。中身は sp_PtrArray / sp_PolyArray か nil）になる。
        # 注釈が nil 許容でなくても、nil 許容の値を渡す呼び出し元があると spinel は引数を広げて boxed にする。
        # 要素のクラスは RBS から取る
        if ctype != "sp_PtrArray*" && ctype != "sp_PolyArray*" && ctype != "sp_RbVal"
          raise Error, "#{what}: RBS は `#{rbs}` ですが、spinel のコンパイル結果は `#{ctype}` です"
        end
        return Ty.new("obj_array", k[1], rbs, ctype, k[2])
      end
      exp = expected_ctype(k[0], k[1])
      if exp != ctype
        hint = ctype == "sp_RbVal" ? "（boxed になっています。メソッド内で型が混ざっていないか確認してください）" : ""
        raise Error, "#{what}: RBS は `#{rbs}` ですが、spinel のコンパイル結果は `#{ctype}` です#{hint}"
      end
      Ty.new(k[0], k[1], rbs, ctype)
    end

    # ブロックの引数と戻り値の型（ファサードが受け渡せる型だけになっている）。ctype は使わない
    def self.block_tys(block, label, classes)
      ps = block.params.map do |r|
        k = kind_of(r, classes)
        raise Error, "#{label}: ブロックの引数の型 `#{r}` は受け渡せません" if k.nil?
        Ty.new(k[0], k[1], r, "", k[2])
      end
      rk = base(block.ret) == "void" ? ["void", false, ""] : kind_of(block.ret, classes)
      raise Error, "#{label}: ブロックの戻り値の型 `#{block.ret}` は受け渡せません" if rk.nil?
      BlockSig.new(ps, Ty.new(rk[0], rk[1], block.ret, "", rk[2]))
    end

    # RBS の型表記を比較用に正規化する（空白と末尾の ? を除く。nil と void は同じ扱い）
    def self.base(rbs)
      t = rbs.gsub(" ", "")
      t = t[0, t.length - 1] if t.end_with?("?")
      t == "nil" ? "void" : t
    end

    # 注釈と spinel の推論結果が、nil 許容を除いて一致するか
    def self.same_shape?(sig, inferred, classes = [])
      return false if sig.params.length != inferred.params.length
      return false unless same_type?(sig.ret, inferred.ret, classes)
      sig.params.each_with_index do |p, i|
        return false unless same_type?(p, inferred.params[i], classes)
      end
      true
    end

    # spinel の --emit-types は、公開クラスの配列（Array[Item]）を untyped と出す。C の型が
    # sp_PtrArray であることは make_ty が確かめる（注釈が効いていなければそこでエラーになる）
    def self.same_type?(annotated, inferred, classes)
      return true if base(annotated) == base(inferred)
      k = kind_of(annotated, classes)
      return false if k.nil?
      # sp_PolyArray のときは Array[untyped] と出る
      return base(inferred) == "untyped" || base(inferred) == "Array[untyped]" if k[0] == "obj_array"
      # Hash[String, Item] は Hash[String, untyped] と出る
      return base(inferred) == "Hash[String,untyped]" if k[0] == "str_obj_hash"
      # Hash[Integer, Item] は Hash[untyped, untyped] と出る
      return base(inferred) == "Hash[untyped,untyped]" if k[0] == "int_obj_hash"
      false
    end

    # 設定・契約ヘッダ・--emit-types の定義情報から IR を作る。
    # names は公開する "Mod.meth"（ファサード関数を含む）、fns はファサード関数の対応表
    def self.build(config, funcs, defs, init_func, names, fns)
      entries = []
      errors = []
      names.each do |name|
        # ファサードの内部の関数（shim だけが呼ぶ）は IR に入れない
        next if name.start_with?(Facade::SLOT_MODULE + ".") || name.start_with?(Facade::POOL_MODULE + ".")
        fn = fns.find { |x| x.entry == name }
        label = name
        unless fn.nil?
          label = fn.cls + ".new" if fn.role == "ctor"
          label = fn.cls + "#" + fn.rmeth if fn.role == "method"
          label = fn.cls + "." + fn.rmeth if fn.role == "cmethod"
          label = "#{fn.cls}#{fn.proc_of == "method" ? "#" : "."}#{fn.rmeth} が返す Proc" if fn.role == "proc_call" || fn.role == "proc_drop"
        end
        dot = name.index(".")
        mod = name[0, dot]
        meth = name[dot + 1, name.length - dot - 1]
        cname = Contract.c_func_name(mod, meth)
        f = funcs[cname]
        if f.nil?
          errors.push("#{label}: 契約ヘッダに #{cname} がありません")
          next
        end
        d = defs[name]
        if d.nil?
          errors.push("#{label}: spinel の型情報に定義が見つかりません")
          next
        end
        begin
          sig = Rbs.annotation_at(d.file, d.line, config.root)
          inferred = Rbs.parse_sig(d.signature, "spinel の推論")
          if sig.nil?
            errors.push("#{label}: inline RBS 注釈がありません（spinel の推論では `#: #{d.signature}`。nil を返しうるなら `?` を付けて def の直前に書いてください）")
            next
          end
          if sig.params.length != f.params.length
            errors.push("#{label} (#{sig.location}): RBS の引数は #{sig.params.length} 個ですが、メソッドは #{f.params.length} 個です")
            next
          end
          unless same_shape?(sig, inferred, config.classes)
            errors.push("#{label} (#{sig.location}): RBS 注釈が spinel に適用されていません（推論結果は `#{d.signature}`）")
            next
          end
          params = []
          procs = fn.nil? ? {} : fn.procs
          i = 0
          while i < f.params.length
            cp = f.params[i]
            pname = cp[1].start_with?("lv_") ? cp[1][3, cp[1].length - 3] : cp[1]
            # Proc 型の引数: ファサードの spb_<名前>_fp / _ctx / _rel の 3 つを 1 つの引数にする
            pn = pname.start_with?("spb_") && pname.end_with?("_fp") ? pname[4, pname.length - 7] : ""
            if pn != "" && procs.key?(pn)
              psig, nullable = procs[pn]
              rbs = "^(#{psig.params.join(", ")}) -> #{psig.ret}"
              rbs = "(#{rbs})?" if nullable
              params.push(Param.new(pn, Ty.new("proc", nullable, rbs, "", "",
                                               block_tys(psig, "#{label} の引数 #{pn}", config.classes))))
              i += 3
              next
            end
            params.push(Param.new(pname, make_ty(sig.params[i], cp[0], "#{label} の引数 #{pname}", config.classes)))
            i += 1
          end
          # 生成コード（C の shim、Rust、C#）は spb で始まる名前を内部で使う（spb_out、spbOut など）。
          # ブロックを取る関数の末尾の spb_blk_fp / spb_blk_ctx はファサードが足したもの
          has_block = !fn.nil? && !fn.block.nil?
          params.each_with_index do |p, i|
            next if has_block && i >= params.length - 2
            if p.name.start_with?("spb")
              raise Error, "#{label} の引数 #{p.name}: spb で始まる引数名は spinbind が内部で使うので、別の名前にしてください"
            end
          end
          ret = make_ty(sig.ret, f.ret, "#{label} の戻り値", config.classes)
          # Proc を返すメソッド: ファサードは Proc の表の番号（Integer。nil なら 0）を返す
          if !fn.nil? && !fn.ret_proc.nil?
            psig, nullable = fn.ret_proc
            rbs = "^(#{psig.params.join(", ")}) -> #{psig.ret}"
            rbs = "(#{rbs})?" if nullable
            ret = Ty.new("proc", nullable, rbs, ret.ctype, "", block_tys(psig, "#{label} の戻り値", config.classes))
          end
          params.each do |p|
            raise Error, "#{label} の引数 #{p.name}: void は引数にできません" if p.ty.void?
          end
          block = has_block ? block_tys(fn.block, label, config.classes) : nil
          if fn.nil?
            entries.push(Entry.new(mod, meth, cname, params, ret, sig.location))
          elsif fn.role == "proc_call" || fn.role == "proc_drop"
            # 返した Proc を呼ぶ / 手放す関数。cls と rmeth は Proc を返したメソッドのもの
            e = Entry.new(fn.cls, fn.rmeth, cname, params, ret, fn.location, fn.role, fn.cls, fn.rmeth)
            e.proc_of = fn.proc_of
            entries.push(e)
          elsif fn.role == "fn"
            # ブロックを取るモジュール関数。名前は元のモジュールと関数（cls がモジュール名）
            entries.push(Entry.new(fn.cls, fn.rmeth, cname, params, ret, fn.location, "fn", "", fn.rmeth, block))
          else
            entries.push(Entry.new(mod, meth, cname, params, ret, fn.location, fn.role, fn.cls, fn.rmeth, block))
          end
        rescue Error => e
          errors.push(e.message)
        end
      end
      raise Error, "エクスポートできないメソッドがあります:\n  " + errors.join("\n  ") unless errors.empty?
      Model.new(init_func, init_func + "_try", entries, config.classes)
    end
  end
end
