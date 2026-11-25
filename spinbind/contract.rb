# Parses the contract header (.h) emitted by spinel --ext-entry.
# Each line declares one function, e.g.
#
#   sp_int sp_Hoge_s_add(sp_int lv_a, sp_int lv_b);
#
# and is split into name, return type and (type, name) params.
module Spinbind
  class CFunc
    attr_reader :name, :ret, :params   # params: [[ctype, name], ...]

    def initialize(name, ret, params)
      @name = name
      @ret = ret
      @params = params
    end
  end

  module Contract
    # Returns { name => CFunc }.
    def self.parse(text)
      funcs = {}
      text.split("\n").each do |raw|
        line = raw.strip
        next if line == "" || line.start_with?("#") || line.start_with?("/*") || line.start_with?("*")
        next unless line.end_with?(");")
        open = line.index("(")
        next if open.nil?
        head = line[0, open].strip
        args = line[open + 1, line.length - open - 3]
        # Declarations taking a function pointer (init's _try helper) are not entries.
        next if args.include?("(")
        sp = split_decl(head)
        next if sp.nil?
        params = []
        if args.strip != "void" && args.strip != ""
          args.split(",").each do |a|
            pd = split_decl(a.strip)
            raise Error, "cannot read an argument in the contract header: #{line}" if pd.nil?
            params.push([pd[0], pd[1]])
          end
        end
        funcs[sp[1]] = CFunc.new(sp[1], sp[0], params)
      end
      funcs
    end

    # "sp_String * lv_s" -> ["sp_String*", "lv_s"] (normalizes whitespace in the type).
    def self.split_decl(s)
      j = s.length - 1
      while j >= 0 && ident_char?(s[j])
        j -= 1
      end
      return nil if j == s.length - 1
      name = s[j + 1, s.length - j - 1]
      ctype = normalize_type(s[0, j + 1])
      return nil if ctype == ""
      [ctype, name]
    end

    def self.normalize_type(t)
      t.gsub("*", " * ").split(" ").join(" ").gsub(" *", "*")
    end

    def self.ident_char?(c)
      (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || (c >= "0" && c <= "9") || c == "_"
    end

    # Contract header function name for a Ruby method, following Spinel's naming.
    def self.c_func_name(mod, meth)
      m = meth
      m = m[0, m.length - 1] + "_p" if m.end_with?("?")
      m = m[0, m.length - 1] + "_bang" if m.end_with?("!")
      "sp_" + mod + "_s_" + m
    end
  end
end
