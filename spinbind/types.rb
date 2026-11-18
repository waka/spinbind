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
    SUPPORTED = "Integer, Float, bool, String, それらの `?`、Array[Integer|Float|String]、" \
                "Hash[String, Integer|String]、Hash[Integer, Integer|String]"

    # RBS の型表記を [kind, nullable] にする。未対応なら nil
    def self.kind_of(rbs)
      t = rbs.strip
      nullable = false
      if t.end_with?("?")
        nullable = true
        t = t[0, t.length - 1].strip
      end
      return ["void", false] if t == "void" && !nullable
      k = SCALARS[t]
      return [k, nullable] unless k.nil?
      if t.start_with?("Array[") && t.end_with?("]")
        e = ELEMS[t[6, t.length - 7].strip]
        return [e + "_array", nullable] unless e.nil?
      end
      if t.start_with?("Hash[") && t.end_with?("]")
        kv = Rbs.split_top(t[5, t.length - 6]).map { |x| x.strip }.join(",")
        h = HASHES[kv]
        return [h, nullable] unless h.nil?
      end
      nil
    end

    # 値型（Integer / Float）の nil 許容は専用の構造体になる
    def self.expected_ctype(kind, nullable)
      return "sp_oint" if kind == "int" && nullable
      return "sp_ofloat" if kind == "float" && nullable
      CTYPES[kind]
    end

    def self.make_ty(rbs, ctype, what)
      k = kind_of(rbs)
      raise Error, "#{what}: 型 `#{rbs}` はエクスポートできません（対応: #{SUPPORTED}）" if k.nil?
      if k[0] == "bool" && k[1]
        raise Error, "#{what}: `bool?` はエクスポートできません"
      end
      exp = expected_ctype(k[0], k[1])
      if exp != ctype
        hint = ctype == "sp_RbVal" ? "（boxed になっています。メソッド内で型が混ざっていないか確認してください）" : ""
        raise Error, "#{what}: RBS は `#{rbs}` ですが、spinel のコンパイル結果は `#{ctype}` です#{hint}"
      end
      Ty.new(k[0], k[1], rbs, ctype)
    end

    # RBS の型表記を比較用に正規化する（空白と末尾の ? を除く。nil と void は同じ扱い）
    def self.base(rbs)
      t = rbs.gsub(" ", "")
      t = t[0, t.length - 1] if t.end_with?("?")
      t == "nil" ? "void" : t
    end

    # 注釈と spinel の推論結果が、nil 許容を除いて一致するか
    def self.same_shape?(sig, inferred)
      return false if sig.params.length != inferred.params.length
      return false if base(sig.ret) != base(inferred.ret)
      sig.params.each_with_index do |p, i|
        return false if base(p) != base(inferred.params[i])
      end
      true
    end

    # 設定・契約ヘッダ・--emit-types の定義情報から IR を作る
    def self.build(config, funcs, defs, init_func)
      entries = []
      errors = []
      config.entries.each do |name|
        dot = name.index(".")
        mod = name[0, dot]
        meth = name[dot + 1, name.length - dot - 1]
        cname = Contract.c_func_name(mod, meth)
        f = funcs[cname]
        if f.nil?
          errors.push("#{name}: 契約ヘッダに #{cname} がありません")
          next
        end
        d = defs[name]
        if d.nil?
          errors.push("#{name}: spinel の型情報に定義が見つかりません")
          next
        end
        begin
          sig = Rbs.annotation_at(d.file, d.line, config.root)
          inferred = Rbs.parse_sig(d.signature, "spinel の推論")
          if sig.nil?
            errors.push("#{name}: inline RBS 注釈がありません（spinel の推論では `#: #{d.signature}`。nil を返しうるなら `?` を付けて def の直前に書いてください）")
            next
          end
          if sig.params.length != f.params.length
            errors.push("#{name} (#{sig.location}): RBS の引数は #{sig.params.length} 個ですが、メソッドは #{f.params.length} 個です")
            next
          end
          unless same_shape?(sig, inferred)
            errors.push("#{name} (#{sig.location}): RBS 注釈が spinel に適用されていません（推論結果は `#{d.signature}`）")
            next
          end
          params = []
          f.params.each_with_index do |cp, i|
            pname = cp[1].start_with?("lv_") ? cp[1][3, cp[1].length - 3] : cp[1]
            params.push(Param.new(pname, make_ty(sig.params[i], cp[0], "#{name} (#{sig.location}) の引数 #{pname}")))
          end
          ret = make_ty(sig.ret, f.ret, "#{name} (#{sig.location}) の戻り値")
          params.each do |p|
            raise Error, "#{name} (#{sig.location}) の引数 #{p.name}: void は引数にできません" if p.ty.void?
          end
          entries.push(Entry.new(mod, meth, cname, params, ret, sig.location))
        rescue Error => e
          errors.push(e.message)
        end
      end
      raise Error, "エクスポートできないメソッドがあります:\n  " + errors.join("\n  ") unless errors.empty?
      Model.new(init_func, init_func + "_try", entries)
    end
  end
end
