# e2e core for stored Procs that are called later

class Item
  #: (String) -> void
  def initialize(name)
    @name = name
  end

  #: () -> String
  def name = @name
end

# Takes a Proc in new, stores it, and calls it from instance methods
class Button
  #: (String, ^(String, Integer) -> void) -> void
  def initialize(label, on_click)
    @label = label
    @on_click = on_click
    @clicks = 0
  end

  #: () -> Integer
  def click
    @clicks += 1
    @on_click.call(@label, @clicks)
    @clicks
  end

  # Replaces the Proc from an instance method
  #: (^(String, Integer) -> void) -> void
  def on_click(handler)
    @on_click = handler
    nil
  end
end

module Bus
  @handlers = []
  @fn = ->(x) { x }
  @fmt = ->(s) { s }
  @filter = ->(it) { true }
  @hook = nil

  # Stores a Proc that returns nothing
  #: (^(Integer) -> void) -> Integer
  def self.on(handler)
    @handlers << handler
    @handlers.length
  end

  #: (Integer) -> Integer
  def self.emit(x)
    @handlers.each { |h| h.call(x) }
    @handlers.length
  end

  # Drops the Proc and runs GC (the host sees the release)
  #: () -> Integer
  def self.clear
    n = @handlers.length
    @handlers = []
    @fn = ->(x) { x }
    @fmt = ->(s) { s }
    @filter = ->(it) { true }
    GC.start
    n
  end

  # Proc returning an Integer
  #: (^(Integer) -> Integer) -> void
  def self.set_fn(f)
    @fn = f
    nil
  end

  #: (Integer) -> Integer
  def self.apply(x) = @fn.call(x) * 10

  # Proc taking and returning a String
  #: (^(String) -> String) -> void
  def self.set_fmt(f)
    @fmt = f
    nil
  end

  #: (String) -> String
  def self.format(s) = "[" + @fmt.call(s) + "]"

  # Proc taking an object and returning a bool
  #: (^(Item) -> bool) -> void
  def self.set_filter(f)
    @filter = f
    nil
  end

  #: (Array[String]) -> Integer
  def self.count(names) = names.count { |n| @filter.call(Item.new(n)) }

  # Nullable Proc (passing nil clears it)
  #: ((^(String) -> void)?) -> void
  def self.set_hook(hook)
    @hook = hook
    nil
  end

  #: (String) -> bool
  def self.fire_hook(s)
    h = @hook
    return false if h.nil?
    h.call(s)
    true
  end
end

# Methods that return Procs
module Maker
  #: (Integer) -> ^(Integer) -> Integer
  def self.adder(n) = ->(x) { x + n }

  # Proc taking a String and an object
  #: (String) -> ^(Item, Integer) -> String
  def self.labeler(prefix) = ->(it, k) { prefix + it.name + "#" + k.to_s }

  # Proc returning nothing (the core counts the calls)
  @calls = 0
  #: () -> ^(String) -> void
  def self.counter = ->(s) { @calls += s.length; nil }

  #: () -> Integer
  def self.calls = @calls || 0

  # Nullable
  #: (bool) -> (^(Integer) -> Integer)?
  def self.maybe(yes) = yes ? ->(x) { x * 2 } : nil

  # Returns the host's Proc as is (it must come back as the host's own closure)
  @saved = ->(x) { x }
  #: (^(Integer) -> Integer) -> void
  def self.keep(f)
    @saved = f
    nil
  end

  #: () -> ^(Integer) -> Integer
  def self.kept = @saved
end

class Item
  # Proc returned by an instance method (captures self)
  #: () -> ^(String) -> String
  def greeter = ->(s) { s + ", " + @name }
end
