# e2e core for inheritance and polymorphism

class Animal
  #: (String) -> void
  def initialize(name)
    @name = name
  end

  #: () -> String
  def name = @name

  #: () -> String
  def speak = "..."

  # Class method (called on a subclass, new builds an instance of that subclass)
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

  # Class method defined only on the subclass
  #: () -> String
  def self.kind = "canine"
end

# Grandchild class (inherits name/initialize from Animal and fetch from Dog)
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

  # Parameter of the parent type (subclass instances are accepted)
  #: (Animal) -> String
  def self.hear(a) = "#{a.name}: #{a.speak}"

  # Parameter of a subclass type (sibling classes are rejected)
  #: (Dog) -> String
  def self.walk(d) = d.fetch

  # Return value of the parent type (actually a Dog or a Cat)
  #: (Integer) -> Animal
  def self.any(i) = i.even? ? Dog.new("d#{i}") : Cat.new("c#{i}")

  # Hash with parent-type values (each one's own speak is called)
  #: (Hash[String, Animal]) -> String
  def self.voices(h) = h.keys.sort.map { |k| "#{k}=#{h[k].speak}" }.join(" ")

  # Array of the parent type. With mixed subclasses, Spinel boxes the elements (sp_PolyArray)
  #: () -> Array[Animal]
  def self.all = [Dog.new("d"), Cat.new("c"), Puppy.new("p")]

  # The receiving side is a pointer array (sp_PtrArray); elements carry their class id, so dispatch works
  #: (Array[Animal]) -> String
  def self.chorus(xs) = xs.map { |x| x.speak }.join(",")

  #: () -> Array[Dog]
  def self.dogs = [Dog.new("d"), Puppy.new("p")]

  #: (Array[Dog]) -> String
  def self.walk_all(xs) = xs.map { |x| x.fetch }.join(",")

  # An array without mixed subclasses stays a pointer array
  #: () -> Array[Cat]
  def self.cats = [Cat.new("c1"), Cat.new("c2")]

  # Integer-keyed Hash whose values mix subclasses
  #: () -> Hash[Integer, Animal]
  def self.numbered
    h = {}
    h[1] = Dog.new("one")
    h[2] = Cat.new("two")
    h
  end

  #: (Hash[Integer, Animal]) -> String
  def self.num_voices(h) = h.keys.sort.map { |k| "#{k}=#{h[k].speak}" }.join(" ")

  # Nullable array of the parent type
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
