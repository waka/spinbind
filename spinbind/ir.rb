# 中間表現（IR）。契約ヘッダ（C の型）と inline RBS（Ruby の型）を突き合わせた結果で、
# shim / Rust / C# の各ジェネレータはこれだけを見る。
module Spinbind
  # 境界を越える値の型
  #   kind: "int" "float" "bool" "str" "void"
  #         "int_array" "float_array" "str_array"
  #         "str_int_hash" "str_str_hash" "int_int_hash" "int_str_hash"
  #   nullable: nil になりうるか（RBS の `T?`）
  #   rbs:      元の RBS 表記
  #   ctype:    契約ヘッダ上の C の型
  class Ty
    attr_reader :kind, :nullable, :rbs, :ctype

    def initialize(kind, nullable, rbs, ctype)
      @kind = kind
      @nullable = nullable
      @rbs = rbs
      @ctype = ctype
    end

    def array?
      @kind.end_with?("_array")
    end

    def hash?
      @kind.end_with?("_hash")
    end

    def void?
      @kind == "void"
    end
  end

  class Param
    attr_reader :name, :ty

    def initialize(name, ty)
      @name = name
      @ty = ty
    end
  end

  # エクスポートする 1 メソッド
  #   mod / meth: Ruby のモジュール名とメソッド名（"Hoge", "valid?"）
  #   c_func:     契約ヘッダ上の関数名（"sp_Hoge_s_valid_p"）
  #   location:   RBS 注釈のある場所（"hoge.rb:12"）
  class Entry
    attr_reader :mod, :meth, :c_func, :params, :ret, :location

    def initialize(mod, meth, c_func, params, ret, location)
      @mod = mod
      @meth = meth
      @c_func = c_func
      @params = params
      @ret = ret
      @location = location
    end

    def ruby_name
      @mod + "." + @meth
    end
  end

  # 生成対象全体
  class Model
    attr_reader :init_func, :try_func, :entries

    def initialize(init_func, try_func, entries)
      @init_func = init_func
      @try_func = try_func
      @entries = entries
    end

    # 人が読むための IR ダンプ
    def dump
      out = "init: #{@init_func}\ntry:  #{@try_func}\n"
      @entries.each do |e|
        out += "\n#{e.ruby_name}  (#{e.c_func}, #{e.location})\n"
        e.params.each do |p|
          out += "  #{p.name}: #{p.ty.rbs}  [#{p.ty.kind}#{p.ty.nullable ? ", nullable" : ""}; #{p.ty.ctype}]\n"
        end
        out += "  -> #{e.ret.rbs}  [#{e.ret.kind}#{e.ret.nullable ? ", nullable" : ""}; #{e.ret.ctype}]\n"
      end
      out
    end
  end
end
