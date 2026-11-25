// e2e test for inheritance and polymorphism from Kotlin (test/e2e/inh_core)
// - Ruby inheritance maps to Kotlin class inheritance; a Dog can be passed as an Animal
// - Values returned as the parent type are objects of their actual class (is / as work)
import inh.Animal
import inh.Cat
import inh.Dog
import inh.Puppy
import inh.Zoo

fun main() {
    val dog = Dog("rex")
    val cat = Zoo.cat("tama")
    val pup = Puppy("chibi")

    // Parent methods called on subclasses (Animal#speak dispatches to the subclass in Ruby)
    println("dog: ${dog.name()} ${dog.speak()} ${dog.fetch()}")
    println("puppy: ${pup.name()} ${pup.speak()} ${pup.fetch()}")
    println("cat: ${cat.name()} ${cat.speak()}")
    println("hear: ${Zoo.hear(dog)} / ${Zoo.hear(cat)} / ${Zoo.hear(pup)}")
    println("walk(puppy): ${Zoo.walk(pup)}")

    // Check values returned as the parent type with is / as
    val a0 = Zoo.any(0)
    val a1 = Zoo.any(1)
    println("is: a0 is Dog=${a0 is Dog} a1 is Dog=${a1 is Dog} a1 is Cat=${a1 is Cat}")
    println("downcast: ${(a0 as Dog).fetch()}")
    if (a1 is Dog) println("unexpected Dog") else println("not a Dog: ${a1.name()}")

    // Upcasts and identity
    val asAnimal: Animal = pup
    println("upcast same object: ${asAnimal.sameObject(pup)}")
    println("round trip: ${(asAnimal as Puppy).speak()}")

    println("voices: ${Zoo.voices(mapOf("a" to dog, "b" to cat))}")
    val all = Zoo.all()
    println("all: ${all.map { "${it.name()}:${it is Dog}" }}")
    println("chorus: ${Zoo.chorus(all)}")
    println("chorus(mixed): ${Zoo.chorus(listOf(dog, cat, pup))}")
    val dogs = Zoo.dogs()
    println("dogs: ${dogs.size} / walk_all: ${Zoo.walkAll(dogs)}")
    println("walk_all(dogs): ${Zoo.walkAll(listOf(dog, Dog("x")))}")
    println("cats: ${Zoo.cats().joinToString(",") { it.name() }}")
    // Class methods: also on subclass companions, and the core sees the call on the subclass
    println("Dog.create is Dog: ${Dog.create("made") is Dog}, Puppy.create is Puppy: ${Puppy.create("pp") is Puppy}")
    println("Cat.add: ${Cat.add(2, 3)} / Dog.kind: ${Dog.kind()} / Puppy.kind: ${Puppy.kind()}")
    val num = Zoo.numbered()
    println("numbered: 1 is Dog ${num[1L] is Dog}, 2 is Cat ${num[2L] is Cat} / num_voices: ${Zoo.numVoices(num)}")
    println("num_voices(mixed): ${Zoo.numVoices(mapOf(7L to pup, 8L to cat))}")
    println("opt_chorus: ${Zoo.optChorus(null)} / ${Zoo.optChorus(listOf(dog, pup))}")
    val ma = Zoo.maybeAll(0)!!
    println("maybe_all: ${Zoo.maybeAll(-1) == null} ${ma.size} / first is Dog: ${ma[0] is Dog}")
    val pets = Zoo.pets()
    for (k in pets.keys.sorted()) {
        val p = pets[k]!!
        println("pet $k: ${p.speak()} dog=${p is Dog}")
    }
}
