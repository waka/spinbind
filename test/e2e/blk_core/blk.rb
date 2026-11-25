# e2e core for blocks (used up within the call)

class Item
  #: (String) -> void
  def initialize(name)
    @name = name
    @hits = 0
  end

  #: () -> String
  def name = @name

  #: () -> Integer
  def hit = (@hits += 1)
end

class Bag
  #: () -> void
  def initialize
    @items = []
  end

  #: (String) -> Integer
  def add(name)
    @items << Item.new(name)
    @items.length
  end

  # Yields an object
  #: () { (Item) -> void } -> Integer
  def each_item(&block)
    @items.each { |x| block.call(x) }
    @items.length
  end

  # Yields several values and uses the block's bool result
  #: (Integer) { (String, Integer) -> bool } -> Integer
  def count_if(base)
    n = 0
    @items.each_with_index { |x, i| n += 1 if yield(x.name, base + i) }
    n
  end

  # Class method taking a block
  #: (Integer) { (Integer) -> String } -> Bag
  def self.build(n)
    b = Bag.new
    n.times { |i| b.add(yield(i)) }
    b
  end
end

module Blk
  #: (Integer) { (Integer) -> void } -> Integer
  def self.each_n(n)
    i = 0
    while i < n
      yield i
      i += 1
    end
    n
  end

  #: (Integer) { (Integer) -> Integer } -> Integer
  def self.map_sum(n)
    s = 0
    n.times { |i| s += yield(i) }
    s
  end

  #: (Array[String]) { (String) -> bool } -> Array[String]
  def self.pick(xs, &blk) = xs.select { |x| blk.call(x) }

  # Block returning a String
  #: (Integer) { (Integer, Float) -> String } -> String
  def self.render(n) = (0...n).map { |i| yield(i, i * 0.5) }.join("|")

  #: (Float) { (Float) -> Float } -> Float
  def self.scale(x) = yield(x) * 2.0

  # Function without a block (does not go through the facade)
  #: (Integer) -> Integer
  def self.plain(n) = n + 1
end
