# e2e core for passing objects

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

  # Class method (on a class unrelated to inheritance)
  #: (String) -> Item
  def self.free(name) = new(name, 0)

  #: (Integer) -> void
  def discount(pct)
    @price = @price * (100 - pct) / 100
  end

  # Operators and setters are not exported (spinbind warns and skips them)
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

# Passes object arrays via instance methods (keeps the array it was created with)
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

  # Passing object arrays
  #: (Integer) -> Array[Item]
  def self.bundle(n)
    a = []
    n.times { |i| a << Item.new("b#{i}", (i + 1) * 10) }
    a
  end

  #: (Array[Item]) -> Integer
  def self.sum(items) = items.sum { |x| x.price }

  # Picks from the received array (returns the same Ruby object)
  #: (Array[Item], Integer) -> Array[Item]
  def self.cheaper(items, limit) = items.select { |x| x.price < limit }

  # Passing Hashes with object values
  #: (Integer) -> Hash[String, Item]
  def self.catalog(n)
    h = {}
    n.times { |i| h["k#{i}"] = Item.new("c#{i}", (i + 1) * 100) }
    h
  end

  #: (Hash[String, Item]) -> Integer
  def self.hprice(h) = h.values.sum { |x| x.price }

  # Returns a value of the received Hash as is (the same Ruby object)
  #: (Hash[String, Item], String) -> Item?
  def self.pick(h, key) = h[key]

  #: (Hash[String, Item]?) -> Integer
  def self.hcount(h) = h.nil? ? -1 : h.size

  # Hash whose values are a class with a nonzero class id (TodoList)
  #: (Hash[String, TodoList]) -> Integer
  def self.caps(h) = h.values.sum { |l| l.cap }

  # Integer-keyed Hash with object values (Spinel boxes the keys too)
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

  # Nullable object array (Spinel boxes the whole array argument)
  #: (Array[Item]?) -> Integer
  def self.opt_sum(items) = items.nil? ? -1 : items.sum { |x| x.price }

  #: (Integer) -> Array[Item]?
  def self.maybe_bundle(n) = n < 0 ? nil : bundle(n)

  # Key that does not fit in int64 (TypeError at the boundary)
  #: () -> Hash[Integer, Item]
  def self.big_key
    h = {}
    h[2 ** 70] = Item.new("big", 1)
    h
  end
end
