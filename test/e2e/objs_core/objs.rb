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
end
