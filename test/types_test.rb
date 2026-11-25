# Tests for RBS annotation parsing and type checks
require "spinbind"

def show(rbs)
  k = Spinbind::Types.kind_of(rbs, ["TodoList"])
  puts k.nil? ? "#{rbs} => unsupported" : "#{rbs} => #{k[0]}#{k[1] ? "?" : ""} #{k[0] == "obj" ? k[2] : Spinbind::Types.expected_ctype(k[0], k[1])}"
end

["Integer", "Integer?", "Float?", "bool", "String?", "void",
 "Array[Integer]", "Array[ String ]?", "Hash[String, Integer]", "Hash[Integer,String]",
 "Hash[String, Float]", "Symbol", "Array[Array[Integer]]", "TodoList?"].each { |r| show(r) }

s = Spinbind::Rbs.parse_sig("(Integer a, Hash[String, Integer], String?) -> Array[Integer]?", "x.rb:1")
puts s.params.join(" | ")
puts s.ret

begin
  Spinbind::Rbs.parse_sig("(?Integer) -> Integer", "x.rb:2")
rescue Spinbind::Error => e
  puts "error: " + e.message
end

# Proc-typed parameters (may be named), stored and called later
s = Spinbind::Rbs.parse_sig("(String, ^(Integer, String) -> bool handler, ^() -> void) -> Integer", "x.rb:3")
puts s.params.join(" | ")
puts s.proc_indexes.join(",")
ps = Spinbind::Rbs.proc_sig(s.params[1], "x.rb:3")
puts ps.params.join(" | ") + " -> " + ps.ret

# Nullable Proc-typed parameter (named)
s = Spinbind::Rbs.parse_sig("((^(String) -> void)? hook) -> (^(Integer) -> Integer)?", "x.rb:5")
puts s.params.join(" | ") + " / " + s.ret
puts Spinbind::Rbs.proc_sig(s.params[0], "x.rb:5").params.join(",") + " " + Spinbind::Rbs.nullable_proc?(s.params[0]).to_s

["(^(Integer) -> void) hook", "^(Integer) { (Integer) -> void } -> void"].each do |p|
  begin
    Spinbind::Rbs.parse_sig("(#{p}) -> void", "x.rb:4")
  rescue Spinbind::Error => e
    puts "error: " + e.message
  end
end

puts Spinbind::Contract.c_func_name("Hoge", "valid?")
f = Spinbind::Contract.parse("sp_String * sp_Hoge_s_greet(sp_String * lv_name);\nvoid sp_Hoge_s_nothing(void);\nint Init_x_try(void (*fn)(void *), void *ctx, const char **cls, const char **msg);\n")
puts f.keys.sort.join(",")
g = f["sp_Hoge_s_greet"]
puts g.ret + " " + g.params.map { |p| p[0] + ":" + p[1] }.join(",")
puts f["sp_Hoge_s_nothing"].params.length
