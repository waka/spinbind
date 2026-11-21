# オブジェクトの受け渡しを通す e2e 用コア

class Item
  #: (String, Integer) -> void
  def initialize(name, price)
    @name = name
    @price = price
  end

  #: () -> String
  def name = @name

  #: () -> Integer
  def price = @price

  # クラスメソッド（継承と関係ないクラス）
  #: (String) -> Item
  def self.free(name) = new(name, 0)

  #: (Integer) -> void
  def discount(pct)
    @price = @price * (100 - pct) / 100
  end

  # 演算子とセッターは公開されない（spinbind は警告を出して飛ばす）
  #: (Integer) -> Integer
  def price=(v)
    @price = v
  end

  #: (Item) -> bool
  def ==(other) = @name == other.name && @price == other.price
end

class TodoList
  #: (Integer) -> void
  def initialize(cap)
    @items = []
    @cap = cap
  end

  #: (String) -> Integer
  def add(title)
    raise ArgumentError, "list is full" if @items.size >= @cap
    @items << title
    @items.size
  end

  #: () -> Array[String]
  def items = @items.dup

  #: () -> bool
  def empty? = @items.empty?

  #: (TodoList) -> TodoList
  def merge(other)
    t = TodoList.new(@cap + other.cap)
    @items.each { |x| t.add(x) }
    other.items.each { |x| t.add(x) }
    t
  end

  #: () -> Integer
  def cap = @cap

  #: (String) -> String?
  def find(prefix)
    @items.each { |x| return x if x.start_with?(prefix) }
    nil
  end

  private

  def secret = 42
end

# インスタンスメソッドでオブジェクトの配列を受け渡す（生成時に受け取った配列を持ち続ける）
class Basket
  #: (Array[Item]) -> void
  def initialize(items)
    @items = items
  end

  #: () -> Array[Item]
  def items = @items

  #: (Integer) -> Array[Item]
  def cheaper_than(limit) = @items.select { |x| x.price < limit }

  #: (Array[Item]) -> Integer
  def add_all(more)
    more.each { |x| @items << x }
    @items.length
  end
end

module Shop
  #: (Item, Item?) -> Integer
  def self.total(a, b) = b.nil? ? a.price : a.price + b.price

  #: (Item, Item) -> Item
  def self.cheapest(a, b) = a.price <= b.price ? a : b

  #: (Item?) -> String
  def self.label(i) = i.nil? ? "(none)" : "#{i.name}: #{i.price}"

  # オブジェクトの配列の受け渡し
  #: (Integer) -> Array[Item]
  def self.bundle(n)
    a = []
    n.times { |i| a << Item.new("b#{i}", (i + 1) * 10) }
    a
  end

  #: (Array[Item]) -> Integer
  def self.sum(items) = items.sum { |x| x.price }

  # 受け取った配列から選んで返す（同じ Ruby オブジェクトが返る）
  #: (Array[Item], Integer) -> Array[Item]
  def self.cheaper(items, limit) = items.select { |x| x.price < limit }

  # オブジェクトを値にする Hash の受け渡し
  #: (Integer) -> Hash[String, Item]
  def self.catalog(n)
    h = {}
    n.times { |i| h["k#{i}"] = Item.new("c#{i}", (i + 1) * 100) }
    h
  end

  #: (Hash[String, Item]) -> Integer
  def self.hprice(h) = h.values.sum { |x| x.price }

  # 受け取った Hash の値をそのまま返す（同じ Ruby オブジェクトが返る）
  #: (Hash[String, Item], String) -> Item?
  def self.pick(h, key) = h[key]

  #: (Hash[String, Item]?) -> Integer
  def self.hcount(h) = h.nil? ? -1 : h.size

  # クラス番号が 0 でないクラス（TodoList）を値にする Hash
  #: (Hash[String, TodoList]) -> Integer
  def self.caps(h) = h.values.sum { |l| l.cap }

  # Integer をキーにしてオブジェクトを値にする Hash（spinel はキーも boxed にする）
  #: (Integer) -> Hash[Integer, Item]
  def self.id_map(n)
    h = {}
    n.times { |i| h[(i + 1) * 10] = Item.new("n#{i}", (i + 1) * 5) }
    h
  end

  #: (Hash[Integer, Item]) -> Integer
  def self.id_total(h) = h.keys.sum + h.values.sum { |x| x.price }

  #: (Hash[Integer, Item], Integer) -> Item?
  def self.id_pick(h, k) = h[k]

  #: (Hash[Integer, Item]?) -> Integer
  def self.id_count(h) = h.nil? ? -1 : h.size

  # nil 許容のオブジェクトの配列（引数は spinel が配列ごと boxed にする）
  #: (Array[Item]?) -> Integer
  def self.opt_sum(items) = items.nil? ? -1 : items.sum { |x| x.price }

  #: (Integer) -> Array[Item]?
  def self.maybe_bundle(n) = n < 0 ? nil : bundle(n)

  # int64 に入らないキー（境界で TypeError になる）
  #: () -> Hash[Integer, Item]
  def self.big_key
    h = {}
    h[2 ** 70] = Item.new("big", 1)
    h
  end
end
