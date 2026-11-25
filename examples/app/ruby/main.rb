# Example app for the spinbind-generated Ruby bindings.
# Run: ruby -I ../../bindings/ruby/lib main.rb (needs the ffi gem).
# With Bundler, add gem "hoge_core", path: "../../bindings/ruby" to the Gemfile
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

# Todo list: classes and objects, blocks, stored Procs, exceptions
list = HogeCore::TodoList.new("home")
# Stored Proc (anything responding to call), called on every add and complete
list.on_change(->(event, item) { puts "change: #{event} #{item.title}" })
milk = list.add("milk")
list.add("bread")
list.add("eggs")
list.complete(milk.id)
# Block
n = list.each_pending { |item| puts "pending: ##{item.id} #{item.title}" }
puts "pending count: #{n}"
# Same Ruby object, so milk sees the result of complete
puts "milk done?: #{milk.done?}"
begin
  list.complete(99)
rescue KeyError => e
  puts "complete(99) raised #{e.class}: #{e.message}"
end
puts "tasks: #{list.tasks.map(&:title).join(", ")}"

# Calls from several threads (serialized inside the library)
ok = 4.times.map do |t|
  Thread.new { (0...2000).all? { |i| HogeCore::Hoge.greet("w#{t}-#{i}") == "Hello, w#{t}-#{i}!" } }
end.map(&:value)
puts "threads: #{ok.all? ? "ok" : "NG"}"
