# すべての型の組み合わせを Ruby から通す e2e テスト
require "kinds"

K = KindsCore::Kinds

def sorted(h) = h.sort.to_h.inspect

puts "flip: #{K.flip(true)}"
puts "echo_opt: #{K.echo_opt("x").inspect} #{K.echo_opt("").inspect} #{K.echo_opt(nil).inspect}"
puts "count_opt: #{K.count_opt([1, 2])} #{K.count_opt([])} #{K.count_opt(nil)}"
puts "upcase_all: #{K.upcase_all(["ab", "", "ß"]).inspect}"
puts "doubles: #{K.doubles([1.5, -2.0]).inspect}"
puts "hsum: #{K.hsum({ "a" => 2, "b" => 5 })}"
puts "swap: #{sorted(K.swap({ "k1" => "v1", "k2" => "v2" }))}"
puts "squares: #{sorted(K.squares({ 1 => 3, 2 => -4 }))}"
puts "tag: #{sorted(K.tag({ 1 => "a", 2 => "b" }))}"
puts "hsum_opt: #{K.hsum_opt({ "a" => 1, "b" => 2 })} #{K.hsum_opt(nil)}"
puts "count_strs: #{K.count_strs(["a", "b", "c"])} #{K.count_strs(nil)}"
puts "or_zero: #{K.or_zero(2.5)} #{K.or_zero(nil)}"
puts "bumped(before): #{K.bumped.inspect}"
K.bump
K.bump
puts "bumped(after): #{K.bumped.inspect}"
puts "split_opt: #{K.split_opt("a,b").inspect} #{K.split_opt("").inspect}"
puts "counts_opt: #{K.counts_opt(3).inspect} #{K.counts_opt(-1).inspect}"
# 不正な UTF-8 は、Ruby では例外にせず、UTF-8 の文字列（valid_encoding? が false）として返す
b = K.binary
puts "binary: #{b.encoding} #{b.valid_encoding?} #{b.bytes.inspect}"
puts "nil_elem: #{K.nil_elem.inspect}"
begin
  h = K.bad_key
  puts "bad_key: unexpected ok #{h.inspect}"
rescue StandardError => e
  puts "bad_key: #{e.class}"
end
# 引数名が生成コードの内部の名前と同じでも動く
puts "shadow: #{K.shadow(7, "ab", ["x", "y", "z"])}"
# NUL を含む文字列もそのまま往復する
puts "nul: #{K.echo_opt("a\0b").bytesize}"
# 型の誤り・nil を許さない引数への nil は TypeError
# （bool は Ruby の真偽のとおり、nil を false として受け付ける）
puts "flip(nil): #{K.flip(nil)}"
[-> { K.hsum(nil) }, -> { K.doubles([1, "x"]) }, -> { K.swap({ "a" => 1 }) }, -> { K.echo_opt(1) }].each do |f|
  f.call
rescue TypeError => e
  puts "type error: #{e.message}"
end
# Integer の配列は 64 ビットに入らない値を RangeError
begin
  K.count_opt([2**70])
rescue RangeError => e
  puts "range: #{e.class}"
end
# String 以外のエンコーディングは UTF-8 にして渡す
puts "encode: #{K.echo_opt("é".encode("ISO-8859-1")).inspect}"
