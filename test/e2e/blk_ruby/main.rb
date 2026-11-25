# e2e test for blocks (used up within the call) as Ruby blocks (test/e2e/blk_core).
# - Blocks may mutate outer variables
# - A block's exception is rethrown as the original when the call fails
# - break returns from the method, next gives the block value, throw goes to catch (as in Ruby)
# - Reentrancy (calling the core from a block, nested blocks) and objects kept after the block
require "blk"

include BlkCore

class Stop < StandardError; end

sum = 0
calls = 0
r = Blk.each_n(4) do |i|
  sum += i
  calls += 1
end
puts "each_n: ret=#{r} sum=#{sum} calls=#{calls}"
puts "map_sum: #{Blk.map_sum(4) { |i| i * i }}"
puts "pick: #{Blk.pick(["a", "bb", "ccc"]) { |s| s.length > 1 }.inspect}"
puts "render: #{Blk.render(3) { |i, f| "#{i}:#{f}" }}"
puts "scale: #{Blk.scale(1.5) { |x| x + 1.0 }}"

# A block's exception is rethrown as is
calls = 0
begin
  Blk.each_n(5) do |i|
    raise Stop, "stopped at #{i}" if i == 2
    calls += 1
  end
rescue Stop => e
  puts "error: #{e.message}, calls=#{calls}"
end

# break / next / throw
calls = 0
r = Blk.each_n(10) do |i|
  break "broke at #{i}" if i == 3
  calls += 1
end
puts "break: #{r.inspect}, calls=#{calls}"
puts "next: #{Blk.map_sum(4) { |i| next 100 if i == 0; i }}"
r = catch(:done) do
  Blk.each_n(10) { |i| throw :done, "thrown at #{i}" if i == 2 }
  "not thrown"
end
puts "throw: #{r}"
def returns_from_block
  BlkCore::Blk.each_n(3) { |i| return "returned at #{i}" if i == 1 }
  "not returned"
rescue LocalJumpError => e
  "LocalJumpError (#{e.reason})"
end
puts "return: #{returns_from_block}"
begin
  Blk.each_n(1)
rescue LocalJumpError => e
  puts "no block: #{e.message}"
end
# Wrong block return type
begin
  Blk.map_sum(2) { |i| "x" }
rescue TypeError => e
  puts "bad block value: #{e.message}"
end

# Objects, reentrancy, nesting
bag = Bag.build(3) { |i| "item#{i}" }
names = []
hits = 0
inner = 0
kept = nil
r2 = bag.each_item do |item|
  names << item.name
  hits += item.hit
  Blk.each_n(3) { |j| inner += j }
  kept = item
end
puts "each_item: ret=#{r2} names=#{names.inspect} hits=#{hits} inner=#{inner}"
# Object kept after the block
puts "kept: #{kept.name} hit=#{kept.hit}"
puts "count_if: #{bag.count_if(2) { |name, k| name.length + k > 6 }}"
# An inner call's exception becomes the outer call's exception
begin
  Blk.each_n(1) { Blk.each_n(1) { raise KeyError, "inner" } }
rescue KeyError => e
  puts "nested error: #{e.class}: #{e.message}"
end
# break inside a nested block is the inner call's return value
r = Blk.each_n(2) { |i| Blk.each_n(5) { |j| break j * 10 if j == 2 } }
puts "nested break: #{r}"
puts "plain: #{Blk.plain(41)}"
# Deep nesting (block calls the core, which takes another block)
def deep(n) = n == 0 ? 1 : BlkCore::Blk.map_sum(1) { deep(n - 1) }
puts "deep: #{deep(50)}"
# Blocks run in another Fiber, yet the caller's fiber-locals (Thread.current[:x]) and Fiber storage (Fiber[:x])
# are readable in the block, and writes come back to the caller (even when it ends in an exception)
Thread.current[:locale] = "ja"
Fiber[:request_id] = 42
seen = []
Blk.each_n(2) do |i|
  seen << [Thread.current[:locale], Fiber[:request_id]]
  Thread.current[:locale] = "en" if i == 1
  Fiber[:request_id] = 43 if i == 1
  Thread.current[:from_block] = i
end
puts "locals: seen=#{seen.inspect} after=#{[Thread.current[:locale], Fiber[:request_id], Thread.current[:from_block]].inspect}"
begin
  Blk.each_n(1) do
    Thread.current[:on_error] = "set"
    raise KeyError, "x"
  end
rescue KeyError
  puts "locals after error: #{Thread.current[:on_error].inspect}"
end
Thread.current[:locale] = nil
Blk.each_n(1) { Thread.current[:from_block] = nil }
puts "locals cleared: #{[Thread.current[:locale], Thread.current[:from_block]].inspect}"
# Same for nested blocks
Thread.current[:depth] = 0
Blk.each_n(1) { Thread.current[:depth] += 1; Blk.each_n(1) { Thread.current[:depth] += 1 } }
puts "nested locals: #{Thread.current[:depth]}"
