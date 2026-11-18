# エクスポートするメソッドの inline RBS 注釈（`#: (Integer) -> String`）を読む。
#
# メソッドの場所は spinel --emit-types から分かっているので、ここではその定義の
# 直前にあるコメント行から `#:` 注釈を探して解析するだけ。
# 契約ヘッダでも --emit-types でも `String` と `String?` が区別できないため、
# nil 許容かどうかはこの注釈を正とする。
module Spinbind
  class Sig
    attr_reader :params, :ret, :location   # params: RBS の型表記の配列

    def initialize(params, ret, location)
      @params = params
      @ret = ret
      @location = location
    end
  end

  module Rbs
    # file の line 行目（1 始まり）にある def の直前の `#:` 注釈を読む。無ければ nil
    def self.annotation_at(file, line, root)
      rel = file.start_with?(root + "/") ? file[root.length + 1, file.length - root.length - 1] : file
      lines = File.read(file).split("\n", -1)
      k = line - 2
      while k >= 0
        c = lines[k].strip
        break unless c.start_with?("#")
        return parse_sig(c[2, c.length - 2].strip, "#{rel}:#{k + 1}") if c.start_with?("#:")
        k -= 1
      end
      nil
    end

    # "(Integer, String?) -> Array[Integer]" を分解する
    def self.parse_sig(s, location)
      raise Error, "#{location}: RBS 注釈は `(引数) -> 戻り値` の形で書いてください: #{s}" unless s.start_with?("(")
      close = matching_paren(s, 0)
      raise Error, "#{location}: RBS 注釈の括弧が閉じていません: #{s}" if close < 0
      inner = s[1, close - 1].strip
      rest = s[close + 1, s.length - close - 1].strip
      raise Error, "#{location}: RBS 注釈に `-> 戻り値` がありません: #{s}" unless rest.start_with?("->")
      ret = rest[2, rest.length - 2].strip
      params = []
      split_top(inner).each do |p|
        p = p.strip
        next if p == ""
        if p.start_with?("?") || p.start_with?("*") || p.include?(":")
          raise Error, "#{location}: 省略可能引数・可変長引数・キーワード引数はエクスポートできません: #{p}"
        end
        params.push(drop_param_name(p))
      end
      Sig.new(params, ret, location)
    end

    # "Integer count" のように名前付きで書かれた引数から型だけを取り出す
    def self.drop_param_name(p)
      parts = split_top_space(p)
      return p if parts.length < 2
      last = parts[parts.length - 1]
      return p unless last[0] >= "a" && last[0] <= "z"
      parts[0, parts.length - 1].join(" ")
    end

    def self.matching_paren(s, pos)
      d = 0
      j = pos
      while j < s.length
        d += 1 if s[j] == "(" || s[j] == "["
        d -= 1 if s[j] == ")" || s[j] == "]"
        return j if d == 0
        j += 1
      end
      -1
    end

    # 括弧の外にあるカンマで分割する
    def self.split_top(s)
      out = []
      d = 0
      cur = ""
      s.each_char do |c|
        d += 1 if c == "(" || c == "["
        d -= 1 if c == ")" || c == "]"
        if c == "," && d == 0
          out.push(cur)
          cur = ""
        else
          cur += c
        end
      end
      out.push(cur)
      out
    end

    # 括弧の外にある空白で分割する
    def self.split_top_space(s)
      out = []
      d = 0
      cur = ""
      s.each_char do |c|
        d += 1 if c == "(" || c == "["
        d -= 1 if c == ")" || c == "]"
        if c == " " && d == 0
          out.push(cur) if cur != ""
          cur = ""
        else
          cur += c
        end
      end
      out.push(cur) if cur != ""
      out
    end
  end
end
