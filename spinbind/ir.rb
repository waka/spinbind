# 中間表現（IR）。契約ヘッダ（C の型）と inline RBS（Ruby の型）を突き合わせた結果で、
# shim / Rust / C# の各ジェネレータはこれだけを見る。
module Spinbind
  # 境界を越える値の型
  #   kind: "int" "float" "bool" "str" "void"
  #         "int_array" "float_array" "str_array" "obj_array"
  #         "str_int_hash" "str_str_hash" "int_int_hash" "int_str_hash" "str_obj_hash"
  #   nullable: nil になりうるか（RBS の `T?`）
  #   rbs:      元の RBS 表記
  #   ctype:    契約ヘッダ上の C の型
  #   cls:      kind が "obj"（公開クラスのインスタンス）、"obj_array"（その配列）、"str_obj_hash"（それを値にする Hash）のときのクラス名
  class Ty
    attr_reader :kind, :nullable, :rbs, :ctype, :cls

    def initialize(kind, nullable, rbs, ctype, cls = "")
      @kind = kind
      @nullable = nullable
      @rbs = rbs
      @ctype = ctype
      @cls = cls
    end

    def obj?
      @kind == "obj"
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
  #   role:       "fn"（モジュール関数）/ "ctor"（クラスの new）/ "method"（インスタンスメソッド）
  #   cls, rmeth: role が ctor / method のときの元のクラス名とメソッド名。
  #               method の場合、params の先頭はレシーバ（self_）
  class Entry
    attr_reader :mod, :meth, :c_func, :params, :ret, :location, :role, :cls, :rmeth

    def initialize(mod, meth, c_func, params, ret, location, role = "fn", cls = "", rmeth = "")
      @mod = mod
      @meth = meth
      @c_func = c_func
      @params = params
      @ret = ret
      @location = location
      @role = role
      @cls = cls
      @rmeth = rmeth == "" ? meth : rmeth
    end

    def ruby_name
      return @cls + ".new" if @role == "ctor"
      return @cls + "#" + @rmeth if @role == "method"
      @mod + "." + @meth
    end

    # ホスト側から見える引数（インスタンスメソッドのレシーバを除く）
    def host_params
      @role == "method" ? @params[1, @params.length - 1] : @params
    end
  end

  # 生成対象全体
  class Model
    attr_reader :init_func, :try_func, :entries, :classes

    def initialize(init_func, try_func, entries, classes = [])
      @init_func = init_func
      @try_func = try_func
      @entries = entries
      @classes = classes
    end

    # モジュール関数だけ
    def functions
      @entries.select { |e| e.role == "fn" }
    end

    # クラス cls の new とインスタンスメソッド
    def members(cls)
      @entries.select { |e| e.role != "fn" && e.cls == cls }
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
