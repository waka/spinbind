# 継承とポリモーフィズムを Ruby から通す e2e テスト（test/e2e/inh_core）
# - Ruby の継承はそのまま Ruby のクラスの継承。Dog は Animal の引数に渡せる
# - 親の型で返ったものも、実際のクラスのオブジェクトなので is_a? / case で子として扱える
require "inh"

include InhCore

dog = Dog.new("rex")
cat = Zoo.cat("tama")
pup = Puppy.new("chibi")

# 親のメソッドを子で呼ぶ（Animal#speak は Ruby 側で子の実装に振り分けられる）
puts "dog: #{dog.name} #{dog.speak} #{dog.fetch}"
puts "puppy: #{pup.name} #{pup.speak} #{pup.fetch}"
puts "cat: #{cat.name} #{cat.speak}"
puts "hear: #{Zoo.hear(dog)} / #{Zoo.hear(cat)} / #{Zoo.hear(pup)}"
puts "walk(puppy): #{Zoo.walk(pup)}"

# 親の型で返ったものを調べる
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
# Dog の配列に Cat は渡せない
begin
  Zoo.walk_all([dog, cat])
rescue TypeError => e
  puts "walk_all(cat): #{e.message}"
end
# クラスメソッド。継承したものも子クラスから呼べ、子から呼ぶと Ruby 側も子から呼ぶ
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
