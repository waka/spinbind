# オブジェクトの受け渡しを Ruby から通す e2e テスト
require "objs"

include ObjsCore

apple = Item.new("apple", 120)
pear = Item.new("pear", 90)
puts "name/price: #{apple.name} #{apple.price}"
puts "total: #{Shop.total(apple, pear)} #{Shop.total(apple, nil)}"

# 同じ Ruby（コア）のオブジェクトが返ると == が真になる（別の包みでも）
cheap = Shop.cheapest(apple, pear)
puts "cheapest is pear: #{cheap == pear} equal?: #{cheap.equal?(pear)} hash: #{cheap.hash == pear.hash}"

# 状態の変化は、同じオブジェクトを指す別の参照からも見える
same = apple
apple.discount(50)
puts "label via alias: #{Shop.label(same)}"
puts "label(nil): #{Shop.label(nil)}"

list = TodoList.new(3)
puts "empty? #{list.empty?}"
list.add("milk")
list.add("bread")
other = TodoList.new(5)
other.add("butter")
merged = list.merge(other)
puts "merged: #{merged.items.inspect} cap=#{merged.cap}"
puts "find: #{merged.find("br").inspect} #{merged.find("zz").inspect}"

list.add("eggs")
begin
  list.add("jam")
  puts "unexpected ok"
rescue => e
  puts "full: #{e.class}: #{e.message}"
end

# 大量に作って捨てる（GC で release → コアの GC で回収）。持っている参照は生き残る
100_000.times { |i| Item.new("tmp-#{i}", i) }
GC.start
puts "pear still alive: #{pear.name}"

# 別スレッドからも使える
shared = TodoList.new(10_000)
4.times.map { |t| Thread.new { 1000.times { |i| shared.add("t#{t}-#{i}") } } }.each(&:join)
puts "threads: #{shared.items.length}"

# オブジェクトの配列
bundle = Shop.bundle(3)
puts "bundle: #{bundle.length} items, sum #{Shop.sum(bundle)}"
cheaper = Shop.cheaper([bundle[0], bundle[2], apple], 25)
puts "cheaper: #{cheaper.length} items, first is bundle[0]: #{cheaper[0] == bundle[0]}"

# コンストラクタとインスタンスメソッドでの配列。一時的な Item は Basket が持つので生き残る
basket = Basket.new([Item.new("x", 5), Item.new("y", 50)])
100_000.times { |i| Item.new("t-#{i}", i) }
GC.start
n = basket.add_all([Item.new("z", 7)])
names = basket.cheaper_than(10).map(&:name)
puts "basket: #{n} items, cheaper_than(10): #{names.inspect}, items: #{basket.items.length}"

# オブジェクトを値にする Hash
cat = Shop.catalog(2)
puts "catalog: #{cat.length} entries #{cat.keys.sort.inspect}, hprice #{Shop.hprice(cat)}"
puts "pick(k1) is the same object: #{Shop.pick(cat, "k1") == cat["k1"]}"
puts "pick(zz): #{Shop.pick({ "a" => apple }, "zz").nil?}"
puts "hcount: #{Shop.hcount(nil)} #{Shop.hcount({ "a" => apple, "b" => pear })}"
puts "caps: #{Shop.caps({ "l" => list, "o" => other })}"
ids = Shop.id_map(2)
puts "id_map: #{ids.keys.sort.inspect}, id_total #{Shop.id_total(ids)}"
puts "id_pick(20) is the same object: #{Shop.id_pick(ids, 20) == ids[20]}"
puts "id_count: #{Shop.id_count(nil)} #{Shop.id_count({ 1 => apple, 2 => pear })}"
# nil 許容のオブジェクトの配列
puts "opt_sum: #{Shop.opt_sum([apple, pear])} #{Shop.opt_sum(nil)}"
puts "maybe_bundle: #{Shop.maybe_bundle(-1)&.length.inspect} #{Shop.maybe_bundle(2)&.length.inspect}"
begin
  Shop.big_key
  puts "big_key: unexpected ok"
rescue TypeError => e
  puts "big_key: #{e.class}"
end
free = Item.free("gift")
puts "Item.free: #{free.name} #{free.price}"
# 別のクラスのオブジェクトを渡すと TypeError
begin
  Shop.total(list, pear)
rescue TypeError => e
  puts "wrong class: #{e.message}"
end
puts "Hash key: #{({ apple => 1 })[Shop.cheapest(apple, Item.new("big", 999))]}"
