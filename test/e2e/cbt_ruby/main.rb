# e2e test for stored Procs in a threaded core as Ruby Procs (test/e2e/cbt_core).
# - Called within a host call, a Proc runs on the calling thread
# - Called from a core Thread, it runs on a non-host thread (the ffi gem's callback thread) and can call the core
# - When the core releases it, the Proc is freed (removed from the bindings' internal table)
require "cbt"

include CbtCore

class Counts
  def initialize
    @lock = Mutex.new
    @on_main = 0
    @off_main = 0
    @sum = 0
  end

  def hit(main, add)
    @lock.synchronize do
      main ? @on_main += 1 : @off_main += 1
      @sum += add
    end
  end

  def show = @lock.synchronize { "main #{@on_main} other #{@off_main}" }
  def total = @lock.synchronize { @sum }
end

def handler(k)
  # Calling the core from here is an ordinary call, even on a core Thread
  ->(x) { k.hit(Thread.current == Thread.main, Cbt.add(x, 100)) }
end

kept = -> { CbtCore::Spb.instance_variable_get(:@kept).size }
a = Counts.new
b = Counts.new
Cbt.on(handler(a))
puts "handlers #{Cbt.on(handler(b))} (kept #{kept.call})"

Cbt.emit(1)
puts "emit: a #{a.show}, b #{b.show}"

5.times { Cbt.emit_async(10) }
done = 0
20_000.times do
  done = Cbt.finished
  break if done >= 5
  sleep 0.001
end
puts "emit_async: finished #{done}, a #{a.show}, b #{b.show}"
puts "sums #{a.total} #{b.total}"

Cbt.clear
Cbt.add(0, 0)
puts "kept after clear #{kept.call}"
