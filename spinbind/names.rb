# 生成物で使う名前の規則。
module Spinbind
  module Names
    # "HTTPClient" -> "http_client", "Hoge" -> "hoge"
    def self.snake(name)
      out = ""
      i = 0
      while i < name.length
        c = name[i]
        upper = c >= "A" && c <= "Z"
        if upper && i > 0
          prev = name[i - 1]
          nxt = i + 1 < name.length ? name[i + 1] : ""
          prev_lower = (prev >= "a" && prev <= "z") || (prev >= "0" && prev <= "9")
          next_lower = nxt != "" && nxt >= "a" && nxt <= "z"
          out += "_" if prev_lower || (prev >= "A" && prev <= "Z" && next_lower)
        end
        out += upper ? c.downcase : c
        i += 1
      end
      out
    end

    # メソッド名の記号を識別子に使える形にする（"valid?" -> "valid_p"）
    def self.meth_ident(meth)
      m = meth
      m = m[0, m.length - 1] + "_p" if m.end_with?("?")
      m = m[0, m.length - 1] + "_bang" if m.end_with?("!")
      m
    end

    # shim が公開する関数名: spb_<lib>_<module>_<method>
    #   クラスの new / インスタンスメソッドは spb_<lib>_<class>_<method>（new は _new）、
    #   クラスメソッドは spb_<lib>_<class>_s_<method>（インスタンスメソッドと区別する）
    def self.shim_func(lib, entry)
      return "spb_" + lib + "_" + snake(entry.cls) + "_s_" + meth_ident(entry.rmeth) if entry.role == "cmethod"
      return "spb_" + lib + "_" + snake(entry.cls) + "_" + meth_ident(entry.rmeth) if entry.role != "fn"
      "spb_" + lib + "_" + snake(entry.mod) + "_" + meth_ident(entry.meth)
    end

    # 生成コード内部で使う識別子（モジュールとメソッドから一意に作る）
    def self.local(entry)
      snake(entry.mod) + "__" + meth_ident(entry.meth)
    end
  end
end
