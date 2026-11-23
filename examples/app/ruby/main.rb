# spinbind が生成した Ruby バインディングの動作確認用アプリ。
# 実行: ruby -I ../../bindings/ruby/lib main.rb（ffi gem が要る）。
# Bundler を使うなら Gemfile に gem "hoge_core", path: "../../bindings/ruby" と書く
require "hoge_core"

puts "add: #{HogeCore::Hoge.add(40, 2)}"
puts "greet: #{HogeCore::Hoge.greet("Ruby")}"
puts "find_index(9): #{HogeCore::Hoge.find_index([5, 7, 9], 9).inspect}"
puts "find_index(4): #{HogeCore::Hoge.find_index([5, 7, 9], 4).inspect}"
puts "half(7): #{HogeCore::Hoge.half(7).inspect}"
puts "half(nil): #{HogeCore::Hoge.half(nil).inspect}"
puts "positive?(-3): #{HogeCore::Hoge.positive?(-3)}"
puts "lengths: #{HogeCore::Hoge.lengths(["a", "bcd", ""]).inspect}"
puts "lengths(utf-8): #{HogeCore::Hoge.lengths(["日本語", "xy"]).inspect}"
puts "sum: #{HogeCore::Hoge.sum([0.5, 1.25, 2.0])}"
puts "sum(empty): #{HogeCore::Hoge.sum([])}"
puts "word_count: #{HogeCore::Hoge.word_count("b a b c b").sort.to_h.inspect}"
begin
  HogeCore::Hoge.check(0)
rescue ArgumentError => e
  puts "check(0) raised #{e.class}: #{e.message}"
end
puts "check(5): #{HogeCore::Hoge.check(5)}"
begin
  HogeCore::Hoge.add("1", 2)
rescue TypeError => e
  puts "add(\"1\", 2) raised #{e.class}: #{e.message}"
end

# 複数スレッドから呼ぶ（ライブラリ内で直列化される）
ok = 4.times.map do |t|
  Thread.new { (0...2000).all? { |i| HogeCore::Hoge.greet("w#{t}-#{i}") == "Hello, w#{t}-#{i}!" } }
end.map(&:value)
puts "threads: #{ok.all? ? "ok" : "NG"}"
