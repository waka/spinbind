# hoge_core: example core for trying out spinbind
require "hoge_core/text"
require "hoge_core/todo"

module Hoge
  #: (Integer, Integer) -> Integer
  def self.add(a, b) = a + b

  #: (String) -> String
  def self.greet(name) = "Hello, " + name + "!"

  # nil when not found
  #: (Array[Integer], Integer) -> Integer?
  def self.find_index(list, v)
    i = 0
    while i < list.length
      return i if list[i] == v
      i += 1
    end
    nil
  end

  #: (Integer?) -> Float?
  def self.half(n) = n.nil? ? nil : n / 2.0

  #: (Integer) -> bool
  def self.positive?(n) = n > 0

  #: (Array[Float]) -> Float
  def self.sum(xs)
    t = 0.0
    xs.each { |x| t += x }
    t
  end

  #: (Integer) -> Integer
  def self.check(n)
    raise ArgumentError, "n must be positive" if n <= 0
    n
  end
end
