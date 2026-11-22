# 保存して後で呼ぶ Proc を通す e2e 用コア

class Item
  #: (String) -> void
  def initialize(name)
    @name = name
  end

  #: () -> String
  def name = @name
end

# new で Proc を受け取って保存し、インスタンスメソッドから呼ぶ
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

  # インスタンスメソッドで Proc を差し替える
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

  # 値を返さない Proc を保存する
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

  # Proc を手放して GC する（ホストに解放が届く）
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

  # 整数を返す Proc
  #: (^(Integer) -> Integer) -> void
  def self.set_fn(f)
    @fn = f
    nil
  end

  #: (Integer) -> Integer
  def self.apply(x) = @fn.call(x) * 10

  # 文字列を受け取って文字列を返す Proc
  #: (^(String) -> String) -> void
  def self.set_fmt(f)
    @fmt = f
    nil
  end

  #: (String) -> String
  def self.format(s) = "[" + @fmt.call(s) + "]"

  # オブジェクトを受け取って真偽値を返す Proc
  #: (^(Item) -> bool) -> void
  def self.set_filter(f)
    @filter = f
    nil
  end

  #: (Array[String]) -> Integer
  def self.count(names) = names.count { |n| @filter.call(Item.new(n)) }

  # nil 許容の Proc（nil を渡すと外す）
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

# Proc を返すメソッド
module Maker
  #: (Integer) -> ^(Integer) -> Integer
  def self.adder(n) = ->(x) { x + n }

  # 文字列とオブジェクトを受け取る Proc
  #: (String) -> ^(Item, Integer) -> String
  def self.labeler(prefix) = ->(it, k) { prefix + it.name + "#" + k.to_s }

  # 値を返さない Proc（呼ばれた回数をコアが数える）
  @calls = 0
  #: () -> ^(String) -> void
  def self.counter = ->(s) { @calls += s.length; nil }

  #: () -> Integer
  def self.calls = @calls || 0

  # nil 許容
  #: (bool) -> (^(Integer) -> Integer)?
  def self.maybe(yes) = yes ? ->(x) { x * 2 } : nil

  # ホストから渡された Proc をそのまま返す（ホストのクロージャに戻ってくる）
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
  # インスタンスメソッドが返す Proc（self を閉じ込める）
  #: () -> ^(String) -> String
  def greeter = ->(s) { s + ", " + @name }
end
