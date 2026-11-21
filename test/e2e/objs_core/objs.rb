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
end
