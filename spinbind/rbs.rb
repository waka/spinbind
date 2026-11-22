# エクスポートするメソッドの inline RBS 注釈（`#: (Integer) -> String`）を読む。
#
# メソッドの場所は spinel --emit-types から分かっているので、ここではその定義の
# 直前にあるコメント行から `#:` 注釈を探して解析するだけ。
# 契約ヘッダでも --emit-types でも `String` と `String?` が区別できないため、
# nil 許容かどうかはこの注釈を正とする。
module Spinbind
  class Sig
    # params: RBS の型表記の配列（Proc 型の引数は `^(Integer) -> void` のまま）。
    # block: ブロックの型（`{ (String) -> bool }`）の Sig、無ければ nil
    attr_reader :params, :ret, :location, :block

    def initialize(params, ret, location, block = nil)
      @params = params
      @ret = ret
      @location = location
      @block = block
    end

    # Proc 型の引数の位置
    def proc_indexes
      out = []
      @params.each_with_index { |p, i| out.push(i) if Rbs.proc_type?(p) }
      out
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

    # "(Integer, String?) -> Array[Integer]" を分解する。ブロックの型
    # （"(Integer) { (String) -> bool } -> Integer"）も読む（ブロックの中にブロックは書けない）
    def self.parse_sig(s, location, in_block = false)
      raise Error, "#{location}: RBS 注釈は `(引数) -> 戻り値` の形で書いてください: #{s}" unless s.start_with?("(")
      close = matching_paren(s, 0)
      raise Error, "#{location}: RBS 注釈の括弧が閉じていません: #{s}" if close < 0
      inner = s[1, close - 1].strip
      rest = s[close + 1, s.length - close - 1].strip
      block = nil
      if rest.start_with?("?{")
        raise Error, "#{location}: 省略可能なブロック（`?{ ... }`）はエクスポートできません: #{s}"
      end
      if rest.start_with?("{")
        raise Error, "#{location}: ブロックの型の中にブロックは書けません: #{s}" if in_block
        e = matching_brace(rest, 0)
        raise Error, "#{location}: RBS 注釈のブロックの `{` が閉じていません: #{s}" if e < 0
        block = parse_sig(rest[1, e - 1].strip, location, true)
        rest = rest[e + 1, rest.length - e - 1].strip
      end
      raise Error, "#{location}: RBS 注釈に `-> 戻り値` がありません: #{s}" unless rest.start_with?("->")
      ret = rest[2, rest.length - 2].strip
      params = []
      split_top(inner).each do |p|
        p = p.strip
        next if p == ""
        if p.start_with?("?") || p.start_with?("*") || p.include?(":")
          raise Error, "#{location}: 省略可能引数・可変長引数・キーワード引数はエクスポートできません: #{p}"
        end
        if p.start_with?("(^")
          raise Error, "#{location}: ブロックの型の中に Proc 型は書けません: #{p}" if in_block
          params.push(nullable_proc_param(p, location))
        elsif p.start_with?("^")
          raise Error, "#{location}: ブロックの型の中に Proc 型は書けません: #{p}" if in_block
          params.push(proc_param(p, location))
        else
          params.push(drop_param_name(p))
        end
      end
      Sig.new(params, ret, location, block)
    end

    # Proc 型（`^(Integer) -> void`）か、nil 許容の Proc 型（`(^(Integer) -> void)?`）か
    def self.proc_type?(t)
      t.start_with?("^") || t.start_with?("(^")
    end

    def self.nullable_proc?(t)
      t.start_with?("(^")
    end

    # nil 許容の Proc 型の引数（`(^(Integer) -> void)?`、名前付きなら `(^(Integer) -> void)? handler`）を、名前を除いた型にする
    def self.nullable_proc_param(p, location)
      close = matching_paren(p, 0)
      rest = close < 0 ? "" : p[close + 1, p.length - close - 1].strip
      unless rest.start_with?("?")
        raise Error, "#{location}: nil 許容の Proc 型は `(^(引数) -> 戻り値)?` の形で書いてください: #{p}"
      end
      "(" + proc_param(p[1, close - 1].strip, location) + ")?"
    end

    # Proc 型の引数（`^(Integer) -> void` や、名前付きの `^(Integer) -> void handler`）を、名前を除いた型にする
    def self.proc_param(p, location)
      close = matching_paren(p, 1)
      raise Error, "#{location}: Proc 型は `^(引数) -> 戻り値` の形で書いてください: #{p}" if p[1] != "(" || close < 0
      rest = p[close + 1, p.length - close - 1].strip
      raise Error, "#{location}: ブロックを取る Proc 型はまだ公開できません: #{p}" if rest.start_with?("{")
      raise Error, "#{location}: Proc 型に `-> 戻り値` がありません: #{p}" unless rest.start_with?("->")
      ret = split_top_space(rest[2, rest.length - 2].strip)
      raise Error, "#{location}: Proc 型の戻り値がありません: #{p}" if ret.empty?
      p[0, close + 1] + " -> " + ret[0]
    end

    # Proc 型（`^(Integer) -> void` か `(^(Integer) -> void)?`）を、引数と戻り値の Sig にする
    def self.proc_sig(t, location)
      t = t[1, t.length - 3].strip if nullable_proc?(t)
      parse_sig(t[1, t.length - 1].strip, location, true)
    end

    def self.matching_brace(s, pos)
      d = 0
      j = pos
      while j < s.length
        d += 1 if s[j] == "{"
        d -= 1 if s[j] == "}"
        return j if d == 0
        j += 1
      end
      -1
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
