# e2e test covering every combination of types from Ruby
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
# Invalid UTF-8 does not raise in Ruby; it comes back as a UTF-8 String with valid_encoding? false
b = K.binary
puts "binary: #{b.encoding} #{b.valid_encoding?} #{b.bytes.inspect}"
puts "nil_elem: #{K.nil_elem.inspect}"
begin
  h = K.bad_key
  puts "bad_key: unexpected ok #{h.inspect}"
rescue StandardError => e
  puts "bad_key: #{e.class}"
end
# Works even when parameter names clash with generated-code internals
puts "shadow: #{K.shadow(7, "ab", ["x", "y", "z"])}"
# Strings containing NUL round-trip unchanged
puts "nul: #{K.echo_opt("a\0b").bytesize}"
# Wrong types, and nil for non-nullable params, raise TypeError
# (bool follows Ruby truthiness and accepts nil as false)
puts "flip(nil): #{K.flip(nil)}"
[-> { K.hsum(nil) }, -> { K.doubles([1, "x"]) }, -> { K.swap({ "a" => 1 }) }, -> { K.echo_opt(1) }].each do |f|
  f.call
rescue TypeError => e
  puts "type error: #{e.message}"
end
# Integer arrays raise RangeError for values outside 64 bits
begin
  K.count_opt([2**70])
rescue RangeError => e
  puts "range: #{e.class}"
end
# Strings in other encodings are converted to UTF-8
puts "encode: #{K.echo_opt("é".encode("ISO-8859-1")).inspect}"
