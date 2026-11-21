# spin.toml を読むための最小限の TOML パーサー。
# 対応: [table] / [a.b] 見出し、文字列（"..." / '...'）、文字列配列（複数行可）、
# 真偽値、整数、コメント。[[array-of-tables]] とインラインテーブルは読み飛ばす
# （spinbind は使わないが、spin.toml に書かれていても壊れないようにする）。
module Spinbind
  class Toml
    def self.parse(text)
      t = Toml.new
      t.load(text)
      t
    end

    def initialize
      @values = {}   # "table\tkey" => スカラー値（文字列化したもの）
      @arrays = {}   # "table\tkey" => 文字列の配列
      @tables = []   # 出現したテーブル名
    end

    # table の key のスカラー値。無ければ ""
    def get(table, key)
      v = @values[table + "\t" + key]
      v.nil? ? "" : v
    end

    # table の key の配列。無ければ空配列
    def get_array(table, key)
      v = @arrays[table + "\t" + key]
      v.nil? ? [] : v
    end

    # key がスカラー値（文字列など）として書かれているか / 配列として書かれているか
    def scalar?(table, key)
      @values.key?(table + "\t" + key)
    end

    def array?(table, key)
      @arrays.key?(table + "\t" + key)
    end

    def has?(table, key)
      k = table + "\t" + key
      @values.key?(k) || @arrays.key?(k)
    end

    def table?(table)
      @tables.include?(table)
    end

    # table 直下のキー一覧（未知キーの検出用）
    def keys(table)
      out = []
      prefix = table + "\t"
      (@values.keys + @arrays.keys).each do |k|
        out.push(k[prefix.length, k.length - prefix.length]) if k.start_with?(prefix)
      end
      out
    end

    def load(text)
      table = ""
      skipping = false
      lines = text.split("\n", -1)
      i = 0
      while i < lines.length
        lineno = i + 1
        line = strip_comment(lines[i]).strip
        i += 1
        next if line == ""
        if line.start_with?("[[")
          # 配列テーブルは spinbind では使わないので、その中身ごと読み飛ばす
          skipping = true
          next
        end
        if line.start_with?("[")
          raise Error, "spin.toml:#{lineno}: テーブル見出しが閉じていません" unless line.end_with?("]")
          table = line[1, line.length - 2].strip
          @tables.push(table) unless @tables.include?(table)
          skipping = false
          next
        end
        eq = line.index("=")
        raise Error, "spin.toml:#{lineno}: `key = value` の形ではありません" if eq.nil?
        key = line[0, eq].strip
        key = key[1, key.length - 2] if key.length >= 2 && key.start_with?("\"") && key.end_with?("\"")
        val = line[eq + 1, line.length - eq - 1].strip
        # 複数行にまたがる配列 / インラインテーブルは括弧が閉じるまで連結する
        while bracket_depth(val) > 0 && i < lines.length
          val += " " + strip_comment(lines[i]).strip
          i += 1
        end
        next if skipping
        store(table, key, val, lineno)
      end
    end

    private

    def store(table, key, val, lineno)
      k = table + "\t" + key
      if val.start_with?("[")
        @arrays[k] = parse_array(val, lineno)
      elsif val.start_with?("{")
        # インラインテーブル（[dependencies] の { path = ... } など）は読まない
        @values[k] = val
      elsif val.start_with?("\"") || val.start_with?("'")
        s = scan_string(val, 0, lineno)
        @values[k] = s[0]
      else
        @values[k] = val
      end
    end

    def parse_array(val, lineno)
      out = []
      body = val.strip
      raise Error, "spin.toml:#{lineno}: 配列が閉じていません" unless body.end_with?("]")
      pos = 1
      while pos < body.length - 1
        c = body[pos]
        if c == " " || c == "," || c == "\t"
          pos += 1
        elsif c == "\"" || c == "'"
          s = scan_string(body, pos, lineno)
          out.push(s[0])
          pos = s[1]
        else
          raise Error, "spin.toml:#{lineno}: 配列の要素は文字列だけに対応しています"
        end
      end
      out
    end

    # text[pos] から始まる文字列リテラルを読む。[値, 次の位置] を返す
    def scan_string(text, pos, lineno)
      q = text[pos]
      out = ""
      j = pos + 1
      while j < text.length
        c = text[j]
        if c == q
          return [out, j + 1]
        elsif c == "\\" && q == "\""
          n = text[j + 1].to_s
          if n == "n"
            out += "\n"
          elsif n == "t"
            out += "\t"
          else
            out += n
          end
          j += 2
        else
          out += c
          j += 1
        end
      end
      raise Error, "spin.toml:#{lineno}: 文字列が閉じていません"
    end

    # 文字列の外にある # 以降を取り除く
    def strip_comment(line)
      q = ""
      j = 0
      while j < line.length
        c = line[j]
        if q != ""
          if c == "\\" && q == "\""
            j += 1
          elsif c == q
            q = ""
          end
        elsif c == "\"" || c == "'"
          q = c
        elsif c == "#"
          return line[0, j]
        end
        j += 1
      end
      line
    end

    # 文字列の外にある開き括弧の数 - 閉じ括弧の数
    def bracket_depth(s)
      d = 0
      q = ""
      j = 0
      while j < s.length
        c = s[j]
        if q != ""
          if c == "\\" && q == "\""
            j += 1
          elsif c == q
            q = ""
          end
        elsif c == "\"" || c == "'"
          q = c
        elsif c == "[" || c == "{"
          d += 1
        elsif c == "]" || c == "}"
          d -= 1
        end
        j += 1
      end
      d
    end
  end
end
