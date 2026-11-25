# Reads the inline RBS annotation (`#: (Integer) -> String`) of exported methods.
#
# Method locations come from spinel --emit-types; this just parses the `#:` comment right
# above each def. Neither the contract header nor --emit-types distinguishes `String`
# from `String?`, so this annotation is authoritative for nilability.
module Spinbind
  class Sig
    # params: RBS type strings (Proc params kept as `^(Integer) -> void`).
    # block: Sig of the block type (`{ (String) -> bool }`), or nil.
    attr_reader :params, :ret, :location, :block

    def initialize(params, ret, location, block = nil)
      @params = params
      @ret = ret
      @location = location
      @block = block
    end

    # Indexes of Proc-typed params.
    def proc_indexes
      out = []
      @params.each_with_index { |p, i| out.push(i) if Rbs.proc_type?(p) }
      out
    end
  end

  module Rbs
    # Reads the `#:` annotation just above the def at file:line (1-based); nil if absent.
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

    # Parses "(Integer, String?) -> Array[Integer]", including a block type
    # ("(Integer) { (String) -> bool } -> Integer"); blocks cannot nest.
    def self.parse_sig(s, location, in_block = false)
      raise Error, "#{location}: an RBS annotation must be in the form `(args) -> ret`: #{s}" unless s.start_with?("(")
      close = matching_paren(s, 0)
      raise Error, "#{location}: unclosed parenthesis in RBS annotation: #{s}" if close < 0
      inner = s[1, close - 1].strip
      rest = s[close + 1, s.length - close - 1].strip
      block = nil
      if rest.start_with?("?{")
        raise Error, "#{location}: optional blocks (`?{ ... }`) cannot be exported: #{s}"
      end
      if rest.start_with?("{")
        raise Error, "#{location}: a block type cannot contain a block: #{s}" if in_block
        e = matching_brace(rest, 0)
        raise Error, "#{location}: unclosed `{` of the block in RBS annotation: #{s}" if e < 0
        block = parse_sig(rest[1, e - 1].strip, location, true)
        rest = rest[e + 1, rest.length - e - 1].strip
      end
      raise Error, "#{location}: RBS annotation has no `-> ret`: #{s}" unless rest.start_with?("->")
      ret = rest[2, rest.length - 2].strip
      params = []
      split_top(inner).each do |p|
        p = p.strip
        next if p == ""
        if p.start_with?("?") || p.start_with?("*") || p.include?(":")
          raise Error, "#{location}: optional, rest or keyword arguments cannot be exported: #{p}"
        end
        if p.start_with?("(^")
          raise Error, "#{location}: a block type cannot contain a Proc type: #{p}" if in_block
          params.push(nullable_proc_param(p, location))
        elsif p.start_with?("^")
          raise Error, "#{location}: a block type cannot contain a Proc type: #{p}" if in_block
          params.push(proc_param(p, location))
        else
          params.push(drop_param_name(p))
        end
      end
      Sig.new(params, ret, location, block)
    end

    # Proc type (`^(Integer) -> void`) or nilable Proc type (`(^(Integer) -> void)?`)?
    def self.proc_type?(t)
      t.start_with?("^") || t.start_with?("(^")
    end

    def self.nullable_proc?(t)
      t.start_with?("(^")
    end

    # Strips the param name from a nilable Proc param (`(^(Integer) -> void)? handler`).
    def self.nullable_proc_param(p, location)
      close = matching_paren(p, 0)
      rest = close < 0 ? "" : p[close + 1, p.length - close - 1].strip
      unless rest.start_with?("?")
        raise Error, "#{location}: a nilable Proc type must be in the form `(^(args) -> ret)?`: #{p}"
      end
      "(" + proc_param(p[1, close - 1].strip, location) + ")?"
    end

    # Strips the param name from a Proc param (`^(Integer) -> void handler`).
    def self.proc_param(p, location)
      close = matching_paren(p, 1)
      raise Error, "#{location}: a Proc type must be in the form `^(args) -> ret`: #{p}" if p[1] != "(" || close < 0
      rest = p[close + 1, p.length - close - 1].strip
      raise Error, "#{location}: Proc types that take a block cannot be exported yet: #{p}" if rest.start_with?("{")
      raise Error, "#{location}: Proc type has no `-> ret`: #{p}" unless rest.start_with?("->")
      ret = split_top_space(rest[2, rest.length - 2].strip)
      raise Error, "#{location}: Proc type has no return type: #{p}" if ret.empty?
      p[0, close + 1] + " -> " + ret[0]
    end

    # Proc type (`^(Integer) -> void` or `(^(Integer) -> void)?`) -> Sig of params and return.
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

    # Type part of a named param such as "Integer count".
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

    # Splits on commas outside brackets.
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

    # Splits on whitespace outside brackets.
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
