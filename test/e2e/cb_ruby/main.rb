# e2e test for stored Procs as Ruby Procs (test/e2e/cb_core).
# - The core stores Procs (also lambdas, Methods, ...) and calls them from later calls
# - A Proc's exception becomes the exception of the call that invoked it (built-in classes kept, others SpinelError)
# - Reentrancy (calling the core from a Proc), passing strings and objects, nullables
# - When the core releases a Proc (GC), it leaves the bindings' internal table
# - Methods returning Procs: invoke with call / [] / to_proc
require "cb"

include CbCore

class Rejected < StandardError; end

# Named Procs (to see by name which ones remain in the table)
NAMES = {}.compare_by_identity
def named(name, f)
  NAMES[f] = name
  f
end

def kept_names
  CbCore::Spb.instance_variable_get(:@kept).values.map { |cb, _| NAMES[cb.instance_variable_get(:@f)] || "?" }.sort
end

sums = { "a" => 0, "b" => 0 }
handler = ->(name) { named(name, ->(x) { raise ArgumentError, "rejected by the host" if x == 99; sums[name] += x; puts "#{name} got #{x}" }) }
Bus.on(handler.("a"))
puts "handlers #{Bus.on(handler.("b"))}"
Bus.emit(3)
Bus.emit(4)
puts "sums #{sums["a"]} #{sums["b"]}"

# A Proc's exception (built-in exception classes are kept)
begin
  Bus.emit(99)
rescue ArgumentError => e
  puts "#{e.class}: #{e.message}"
end

# Proc with a return value, and reentrancy from inside it
Bus.set_fn(named("fn", ->(x) { x + 1 }))
puts "apply #{Bus.apply(4)}"
Bus.on(named("reenter", ->(x) { puts "reenter got #{x}, apply gave #{Bus.apply(x)}" }))
Bus.emit(5)

# Proc taking and returning a string (a Method works too)
def angle(s) = "<#{s}>"
Bus.set_fmt(named("fmt", method(:angle)))
puts "format #{Bus.format("hi")}"

# Proc taking an object
Bus.set_filter(named("filter", ->(it) { it.name.start_with?("a") }))
puts "count #{Bus.count(["apple", "bob", "avocado"])}"

# Host-only exception classes become SpinelError (class_name holds the original)
Bus.set_fn(named("fn2", ->(x) { raise Rejected, "rejected by the host" if x < 0; x }))
begin
  Bus.apply(-1)
rescue CbCore::SpinelError => e
  puts "SpinelError #{e.class_name}: #{e.message}"
end
puts "apply #{Bus.apply(2)}"
# A wrong return type is a TypeError
Bus.set_fn(named("fn3", ->(x) { "not an integer" }))
begin
  Bus.apply(1)
rescue TypeError => e
  puts "TypeError: #{e.message}"
end
Bus.set_fn(named("fn4", ->(x) { x * 10 }))

# Nullable Proc
Bus.set_hook(named("hook", ->(s) { puts "hook got #{s}" }))
puts "fired #{Bus.fire_hook("x")}"
Bus.set_hook(nil)
puts "fired #{Bus.fire_hook("y")}"
begin
  Bus.set_fn(nil)
rescue TypeError => e
  puts "set_fn(nil): #{e.message}"
end

# Methods returning Procs
add5 = Maker.adder(5)
puts "adder #{add5.call(10)} #{add5.(1)} #{add5[2]} #{[1, 2].map(&add5).inspect}"
apple = Item.new("apple")
puts "labeler #{Maker.labeler("item:").call(apple, 3)}"
cnt = Maker.counter
cnt.call("abc")
cnt.call("de")
puts "counter #{Maker.calls}"
may = Maker.maybe(true)
none = Maker.maybe(false)
puts "maybe #{may.call(4)}, none is #{none.nil? ? "nil" : "not nil"}"
# Proc returned by an instance method (captures self); callable from another thread
greet = apple.greeter
puts "greeter #{Thread.new { greet.call("hello") }.value}"
# The host's Proc comes back as is
Maker.keep(named("keep", ->(x) { x + 1 }))
puts "kept #{Maker.kept.call(41)}"

# Proc passed to new, and replacing it from an instance method
btn = Button.new("ok", named("click1", ->(label, n) { puts "click1: #{label} clicked #{n}" }))
btn.click
btn.on_click(named("click2", ->(label, n) { puts "click2: #{label} clicked #{n}" }))
btn.click

puts "kept before clear #{kept_names.inspect}"
# Removed from the table when the core releases it (click2 held by Button and Maker.keep's keep stay)
puts "cleared #{Bus.clear}"
puts "kept after clear #{kept_names.inspect}"
puts "exit"
