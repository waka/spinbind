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
      if entry.role == "proc_call" || entry.role == "proc_drop"
        base = "spb_" + lib + "_" + snake(entry.cls) + (entry.proc_of == "cmethod" ? "_s_" : "_") + meth_ident(entry.rmeth)
        return base + (entry.role == "proc_call" ? "_proc_call" : "_proc_drop")
      end
      return "spb_" + lib + "_" + snake(entry.cls) + "_s_" + meth_ident(entry.rmeth) if entry.role == "cmethod"
      return "spb_" + lib + "_" + snake(entry.cls) + "_" + meth_ident(entry.rmeth) if entry.role != "fn"
      "spb_" + lib + "_" + snake(entry.mod) + "_" + meth_ident(entry.meth)
    end

    # "todo_list" -> "TodoList"、"hoge-core" -> "HogeCore"、"valid?" -> "Valid"（_ - ? ! を区切りにして落とす）
    def self.pascal(name)
      out = ""
      up = true
      name.each_char do |c|
        if c == "_" || c == "-" || c == "?" || c == "!"
          up = true
          next
        end
        out += up ? c.upcase : c
        up = false
      end
      out
    end

    # "find_index" -> "findIndex"（引数名。Swift のラベルと C# の引数名）
    def self.camel(name)
      parts = name.split("_").reject { |w| w == "" }
      return name if parts.empty?
      out = parts[0]
      parts[1, parts.length - 1].each { |w| out += w[0, 1].upcase + w[1, w.length - 1] }
      out
    end

    # メソッドが返す Proc を包む型の名前（Rust / C#）: "Maker.adder" -> "MakerAdderProc"
    def self.proc_struct(entry)
      owner = entry.role == "fn" ? entry.mod : entry.cls
      owner + (entry.role == "cmethod" || entry.proc_of == "cmethod" ? "S" : "") + pascal(entry.rmeth) + "Proc"
    end

    # 生成コード内部で使う識別子（モジュールとメソッドから一意に作る）
    def self.local(entry)
      if entry.role == "proc_call" || entry.role == "proc_drop"
        return snake(entry.cls) + "__" + (entry.proc_of == "cmethod" ? "s__" : "") + meth_ident(entry.rmeth) + "__" + entry.role
      end
      snake(entry.mod) + "__" + meth_ident(entry.meth)
    end
  end
end
