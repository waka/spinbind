# Tests for extracting definitions from the --emit-types JSON
require "spinbind"

json = <<J
{"types":[
 {"file":"/r/core.rb","line":3,"col":2,"kind":"DefNode","name":"add","owner":"Hoge","singleton":true,"signature":"(Integer, Integer) -> Integer","return_nullable":false},
 {"file":"/r/core.rb","line":3,"col":14,"kind":"RequiredParameterNode","name":"a","type":"int","rbs":"Integer","nullable":false},
 {"file":"core/text.rb","line":7,"col":2,"kind":"DefNode","name":"valid?","owner":"Hoge","singleton":true,"signature":"(String) -> bool"},
 {"file":"/r/core.rb","line":9,"col":2,"kind":"DefNode","name":"add","owner":"Hoge","signature":"(Integer) -> Integer"},
 {"file":"/r/core.rb","line":12,"col":2,"kind":"DefNode","name":"other","owner":"Hoge","singleton":true,"signature":"() -> nil"}
],"diagnostics":[]}
J

defs = Spinbind::EmitTypes.collect(json, ["Hoge.add", "Hoge.valid?", "Hoge.missing"], "/r")
defs.keys.sort.each do |k|
  d = defs[k]
  puts "#{k} #{d.file}:#{d.line} #{d.signature}"
end
puts defs.key?("Hoge.missing")

a = Spinbind::Rbs.parse_sig("(Integer?, String) -> Float?", "a")
b = Spinbind::Rbs.parse_sig("(Integer, String) -> Float", "b")
c = Spinbind::Rbs.parse_sig("(Integer, Integer) -> Float", "c")
v = Spinbind::Rbs.parse_sig("() -> void", "v")
n = Spinbind::Rbs.parse_sig("() -> nil", "n")
puts Spinbind::Types.same_shape?(a, b)
puts Spinbind::Types.same_shape?(a, c)
puts Spinbind::Types.same_shape?(v, n)

# Block types
bs = Spinbind::Rbs.parse_sig("(Integer) { (String, Item) -> bool } -> Integer", "bs")
puts [bs.params.join(","), bs.block.params.join(","), bs.block.ret, bs.ret, bs.block.block.nil?].join(" | ")
nb = Spinbind::Rbs.parse_sig("() { () -> void } -> void", "nb")
puts [nb.params.length, nb.block.params.length, nb.block.ret].join(" | ")
puts Spinbind::Rbs.parse_sig("(Integer) -> Integer", "x").block.nil?
begin
  Spinbind::Rbs.parse_sig("() { () { () -> void } -> void } -> void", "nested")
  puts "nested: unexpected ok"
rescue Spinbind::Error => e
  puts "nested: error"
end
