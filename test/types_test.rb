# RBS 注釈の解析と型判定のテスト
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

puts Spinbind::Contract.c_func_name("Hoge", "valid?")
f = Spinbind::Contract.parse("sp_String * sp_Hoge_s_greet(sp_String * lv_name);\nvoid sp_Hoge_s_nothing(void);\nint Init_x_try(void (*fn)(void *), void *ctx, const char **cls, const char **msg);\n")
puts f.keys.sort.join(",")
g = f["sp_Hoge_s_greet"]
puts g.ret + " " + g.params.map { |p| p[0] + ":" + p[1] }.join(",")
puts f["sp_Hoge_s_nothing"].params.length
