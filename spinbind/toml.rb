# Minimal TOML parser for spin.toml.
# Supports [table] / [a.b] headers, strings ("..." / '...'), string arrays (multi-line),
# booleans, integers and comments. [[array-of-tables]] and inline tables are skipped
# (spinbind doesn't use them, but they must not break parsing).
module Spinbind
  class Toml
    def self.parse(text)
      t = Toml.new
      t.load(text)
      t
    end

    def initialize
      @values = {}   # "table\tkey" => scalar value (as a string)
      @arrays = {}   # "table\tkey" => array of strings
      @tables = []   # table names seen
    end

    # Scalar value of table.key, or "".
    def get(table, key)
      v = @values[table + "\t" + key]
      v.nil? ? "" : v
    end

    # Array value of table.key, or [].
    def get_array(table, key)
      v = @arrays[table + "\t" + key]
      v.nil? ? [] : v
    end

    # Whether key was written as a scalar / as an array.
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

    # Keys directly under table (for unknown-key detection).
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
          # spinbind doesn't use arrays of tables; skip them with their contents.
          skipping = true
          next
        end
        if line.start_with?("[")
          raise Error, "spin.toml:#{lineno}: unclosed table header" unless line.end_with?("]")
          table = line[1, line.length - 2].strip
          @tables.push(table) unless @tables.include?(table)
          skipping = false
          next
        end
        eq = line.index("=")
        raise Error, "spin.toml:#{lineno}: not in the form `key = value`" if eq.nil?
        key = line[0, eq].strip
        key = key[1, key.length - 2] if key.length >= 2 && key.start_with?("\"") && key.end_with?("\"")
        val = line[eq + 1, line.length - eq - 1].strip
        # Join multi-line arrays / inline tables until the brackets close.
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
        # Inline tables (e.g. { path = ... } in [dependencies]) are ignored.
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
      raise Error, "spin.toml:#{lineno}: unclosed array" unless body.end_with?("]")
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
          raise Error, "spin.toml:#{lineno}: only strings are supported as array elements"
        end
      end
      out
    end

    # Reads a string literal at text[pos]; returns [value, next_pos].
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
      raise Error, "spin.toml:#{lineno}: unclosed string"
    end

    # Strips a # comment outside strings.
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

    # Open minus close brackets outside strings.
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
