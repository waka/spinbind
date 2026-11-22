# 中間表現（IR）。契約ヘッダ（C の型）と inline RBS（Ruby の型）を突き合わせた結果で、
# shim / Rust / C# の各ジェネレータはこれだけを見る。
module Spinbind
  # 境界を越える値の型
  #   kind: "int" "float" "bool" "str" "void"
  #         "int_array" "float_array" "str_array" "obj_array"
  #         "str_int_hash" "str_str_hash" "int_int_hash" "int_str_hash" "str_obj_hash" "int_obj_hash"
  #   nullable: nil になりうるか（RBS の `T?`）
  #   rbs:      元の RBS 表記
  #   ctype:    契約ヘッダ上の C の型
  #   cls:      kind が "obj"（公開クラスのインスタンス）、"obj_array"（その配列）、"str_obj_hash" / "int_obj_hash"（それを値にする Hash）のときのクラス名
  #   sig:      kind が "proc"（コアが保存して後で呼ぶ Proc。`^(Integer) -> void`）のときの引数と戻り値（BlockSig）
  class Ty
    attr_reader :kind, :nullable, :rbs, :ctype, :cls, :sig

    def initialize(kind, nullable, rbs, ctype, cls = "", sig = nil)
      @kind = kind
      @nullable = nullable
      @rbs = rbs
      @ctype = ctype
      @cls = cls
      @sig = sig
    end

    def proc?
      @kind == "proc"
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
  # ブロックの型。params: ブロックの引数の Ty の配列、ret: ブロックの戻り値の Ty
  class BlockSig
    attr_reader :params, :ret

    def initialize(params, ret)
      @params = params
      @ret = ret
    end
  end

  class Entry
    # block: ブロックを取るなら BlockSig（params の末尾 2 つはファサードが足したホストの関数ポインタと状態）
    attr_reader :mod, :meth, :c_func, :params, :ret, :location, :role, :cls, :rmeth, :block

    # role が "proc_call" / "proc_drop"（メソッドが返した Proc を呼ぶ / 手放す関数）のとき、Proc を返したメソッドの role
    attr_accessor :proc_of

    def initialize(mod, meth, c_func, params, ret, location, role = "fn", cls = "", rmeth = "", block = nil)
      @mod = mod
      @meth = meth
      @c_func = c_func
      @params = params
      @ret = ret
      @location = location
      @role = role
      @cls = cls
      @rmeth = rmeth == "" ? meth : rmeth
      @block = block
    end

    # role: "fn"（モジュール関数）、"ctor"（new）、"method"（インスタンスメソッド）、"cmethod"（クラスメソッド）
    def ruby_name
      return @cls + ".new" if @role == "ctor"
      return @cls + "#" + @rmeth if @role == "method"
      return @cls + "." + @rmeth if @role == "cmethod"
      if @role == "proc_call" || @role == "proc_drop"
        return @cls + (@proc_of == "method" ? "#" : ".") + @rmeth + (@role == "proc_call" ? " が返す Proc の呼び出し" : " が返す Proc の解放")
      end
      @mod + "." + @meth
    end

    def proc_fn?
      @role == "proc_call" || @role == "proc_drop"
    end

    # ホスト側から見える引数（インスタンスメソッドのレシーバと、ブロックの関数ポインタ・状態を除く）
    def host_params
      # 返した Proc を呼ぶ関数（proc_call）の先頭は Proc の番号
      ps = @role == "method" || @role == "proc_call" ? @params[1, @params.length - 1] : @params
      ps = ps[0, ps.length - 2] if @block
      ps
    end

    # ブロックの関数ポインタと状態を除いた、関数そのものの引数（レシーバを含む）
    def own_params
      @block ? @params[0, @params.length - 2] : @params
    end
  end

  # 生成対象全体
  class Model
    attr_reader :init_func, :try_func, :entries, :classes
    # 公開クラス -> 一番近い公開された祖先のクラス（無ければ ""）
    attr_accessor :parents

    def initialize(init_func, try_func, entries, classes = [])
      @init_func = init_func
      @try_func = try_func
      @entries = entries
      @classes = classes
      @parents = {}
    end

    def parent(cls)
      p = @parents[cls]
      p.nil? ? "" : p
    end

    # 近い順の公開された祖先
    def ancestors(cls)
      out = []
      p = parent(cls)
      while p != ""
        out.push(p)
        p = parent(p)
      end
      out
    end

    # 公開された子孫を持つか
    def subclasses?(cls)
      @classes.any? { |c| ancestors(c).include?(cls) }
    end

    # cls と、その公開された子孫（子孫が先）
    def self_and_descendants(cls)
      class_order.select { |c| c == cls || ancestors(c).include?(cls) }
    end

    # 公開クラスを深い順（子孫が先）に並べたもの。spb_<lib>_class_of の番号はこの順
    def class_order
      depth = {}
      max = 0
      @classes.each do |c|
        depth[c] = ancestors(c).length
        max = depth[c] if depth[c] > max
      end
      out = []
      d = max
      while d >= 0
        @classes.each { |c| out.push(c) if depth[c] == d }
        d -= 1
      end
      out
    end

    def class_index(cls)
      class_order.index(cls)
    end

    # 公開された祖先が同じ名前のインスタンスメソッドを公開しているか（ホスト側では祖先のものを継承して使う）
    def inherited_member?(cls, rmeth)
      ancestors(cls).any? { |a| members(a).any? { |e| e.role == "method" && e.rmeth == rmeth } }
    end

    # モジュール関数だけ
    def functions
      @entries.select { |e| e.role == "fn" }
    end

    # クラス cls の new とインスタンスメソッド
    def members(cls)
      @entries.select { |e| e.role != "fn" && !e.proc_fn? && e.cls == cls }
    end

    # Proc を返すメソッド e の、返した Proc を呼ぶ関数（role: "proc_call"）と手放す関数（"proc_drop"）
    def proc_fn(e, role)
      @entries.find { |x| x.role == role && x.cls == (e.role == "fn" ? e.mod : e.cls) && x.rmeth == e.rmeth && x.proc_of == e.role }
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
