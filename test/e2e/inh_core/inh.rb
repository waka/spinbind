# 継承とポリモーフィズムを通す e2e 用コア

class Animal
  #: (String) -> void
  def initialize(name)
    @name = name
  end

  #: () -> String
  def name = @name

  #: () -> String
  def speak = "..."

  # クラスメソッド（子クラスから呼ぶと、new は子クラスのインスタンスを作る）
  #: (String) -> Animal
  def self.create(name) = new(name)

  #: (Integer, Integer) -> Integer
  def self.add(a, b) = a + b
end

class Dog < Animal
  #: () -> String
  def speak = "Woof"

  #: () -> String
  def fetch = "#{@name} fetches"

  # 子クラスだけのクラスメソッド
  #: () -> String
  def self.kind = "canine"
end

# 孫のクラス（name と initialize は Animal、fetch は Dog から継承する）
class Puppy < Dog
  #: () -> String
  def speak = "Yip"
end

class Cat < Animal
  #: () -> String
  def speak = "Meow"
end

module Zoo
  #: (String) -> Dog
  def self.dog(n) = Dog.new(n)

  #: (String) -> Cat
  def self.cat(n) = Cat.new(n)

  # 親の型の引数（子クラスのインスタンスも渡せる）
  #: (Animal) -> String
  def self.hear(a) = "#{a.name}: #{a.speak}"

  # 子クラスの型の引数（兄弟のクラスは渡せない）
  #: (Dog) -> String
  def self.walk(d) = d.fetch

  # 親の型の戻り値（実際は Dog か Cat）
  #: (Integer) -> Animal
  def self.any(i) = i.even? ? Dog.new("d#{i}") : Cat.new("c#{i}")

  # 親の型を値にする Hash（それぞれの speak が呼ばれる）
  #: (Hash[String, Animal]) -> String
  def self.voices(h) = h.keys.sort.map { |k| "#{k}=#{h[k].speak}" }.join(" ")

  # 親の型の配列。子クラスのインスタンスが混ざる配列を返すと、spinel は要素を boxed にする（sp_PolyArray）
  #: () -> Array[Animal]
  def self.all = [Dog.new("d"), Cat.new("c"), Puppy.new("p")]

  # 受け取る側はポインタの配列（sp_PtrArray）。要素は自分のクラス番号を持つので呼び分けられる
  #: (Array[Animal]) -> String
  def self.chorus(xs) = xs.map { |x| x.speak }.join(",")

  #: () -> Array[Dog]
  def self.dogs = [Dog.new("d"), Puppy.new("p")]

  #: (Array[Dog]) -> String
  def self.walk_all(xs) = xs.map { |x| x.fetch }.join(",")

  # 子クラスの混ざらない配列はポインタの配列のまま
  #: () -> Array[Cat]
  def self.cats = [Cat.new("c1"), Cat.new("c2")]

  # Integer キーで、値に子クラスが混ざる Hash
  #: () -> Hash[Integer, Animal]
  def self.numbered
    h = {}
    h[1] = Dog.new("one")
    h[2] = Cat.new("two")
    h
  end

  #: (Hash[Integer, Animal]) -> String
  def self.num_voices(h) = h.keys.sort.map { |k| "#{k}=#{h[k].speak}" }.join(" ")

  # nil 許容の親の型の配列
  #: (Array[Animal]?) -> String
  def self.opt_chorus(xs) = xs.nil? ? "silence" : chorus(xs)

  #: (Integer) -> Array[Animal]?
  def self.maybe_all(n) = n < 0 ? nil : all

  #: () -> Hash[String, Animal]
  def self.pets
    h = {}
    h["rex"] = Dog.new("rex")
    h["tama"] = Cat.new("tama")
    h
  end
end
