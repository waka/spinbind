# e2e test for inheritance and polymorphism from Ruby (test/e2e/inh_core)
# - Ruby inheritance maps to Ruby class inheritance; a Dog can be passed as an Animal
# - Values returned as the parent type are objects of their actual class (is_a? / case work)
require "inh"

include InhCore

dog = Dog.new("rex")
cat = Zoo.cat("tama")
pup = Puppy.new("chibi")

# Parent methods called on subclasses (Animal#speak dispatches to the subclass in Ruby)
puts "dog: #{dog.name} #{dog.speak} #{dog.fetch}"
puts "puppy: #{pup.name} #{pup.speak} #{pup.fetch}"
puts "cat: #{cat.name} #{cat.speak}"
puts "hear: #{Zoo.hear(dog)} / #{Zoo.hear(cat)} / #{Zoo.hear(pup)}"
puts "walk(puppy): #{Zoo.walk(pup)}"

# Inspect values returned as the parent type
a0 = Zoo.any(0)
a1 = Zoo.any(1)
puts "is: a0 is Dog=#{a0.is_a?(Dog)} a1 is Dog=#{a1.is_a?(Dog)} a1 is Cat=#{a1.is_a?(Cat)}"
puts "classes: #{[a0, a1, pup].map(&:class).inspect}"
puts "downcast: #{a0.fetch}"
puts(a1.is_a?(Dog) ? "unexpected Dog" : "not a Dog: #{a1.name}")
puts "ancestors: #{Puppy.ancestors.take(3).inspect}"

puts "any(2): #{Zoo.any(2).class}"
puts "voices: #{Zoo.voices({ "a" => dog, "b" => cat })}"
all = Zoo.all
puts "all: #{all.map { |x| "#{x.name}:#{x.is_a?(Dog)}" }.inspect}"
puts "chorus: #{Zoo.chorus(all)}"
puts "chorus(mixed): #{Zoo.chorus([dog, cat, pup])}"
dogs = Zoo.dogs
puts "dogs: #{dogs.length} / walk_all: #{Zoo.walk_all(dogs)}"
puts "walk_all(dogs): #{Zoo.walk_all([dog, Dog.new("x")])}"
puts "cats: #{Zoo.cats.map(&:name).join(",")}"
# A Cat cannot go into a Dog array
begin
  Zoo.walk_all([dog, cat])
rescue TypeError => e
  puts "walk_all(cat): #{e.message}"
end
# Class methods: inherited ones work on subclasses, and the core sees the call on the subclass
puts "Dog.create is Dog: #{Dog.create("made").is_a?(Dog)}, Puppy.create is Puppy: #{Puppy.create("pp").is_a?(Puppy)}"
puts "Cat.add: #{Cat.add(2, 3)} / Dog.kind: #{Dog.kind} / Puppy.kind: #{Puppy.kind}"
num = Zoo.numbered
puts "numbered: 1 is Dog #{num[1].is_a?(Dog)}, 2 is Cat #{num[2].is_a?(Cat)} / num_voices: #{Zoo.num_voices(num)}"
puts "num_voices(mixed): #{Zoo.num_voices({ 7 => pup, 8 => cat })}"
puts "opt_chorus: #{Zoo.opt_chorus(nil)} / #{Zoo.opt_chorus([dog, pup])}"
ma = Zoo.maybe_all(0)
puts "maybe_all: #{Zoo.maybe_all(-1).nil?} #{ma.length} / first is Dog: #{ma[0].is_a?(Dog)}"
pets = Zoo.pets
pets.keys.sort.each { |k| puts "pet #{k}: #{pets[k].speak} dog=#{pets[k].is_a?(Dog)}" }
