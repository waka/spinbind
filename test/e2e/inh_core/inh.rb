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
end

class Dog < Animal
  #: () -> String
  def speak = "Woof"

  #: () -> String
  def fetch = "#{@name} fetches"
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

  #: () -> Hash[String, Animal]
  def self.pets
    h = {}
    h["rex"] = Dog.new("rex")
    h["tama"] = Cat.new("tama")
    h
  end
end
