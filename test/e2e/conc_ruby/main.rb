# e2e test for concurrent (host calls run in parallel) from Ruby (test/e2e/conc_core).
# The GVL is released during calls, so calls from Ruby threads run in parallel too.
# Timings vary by machine, so stdout gets only verdicts (actual times go to stderr)
require "conc"

include ConcCore

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

puts "add: #{Conc.add(40, 2)}"

# Other calls finish during a slow call (and exceptions do not get mixed up)
t0 = now
slow = Thread.new { Conc.work(1500); now - t0 }
sleep 0.02
fast = (1..3).map do |id|
  Thread.new do
    bad = 0
    100.times do |i|
      bad += 1 if Conc.add(id, i) != id + i
      x = id * 1000 + i
      begin
        bad += 1 if Conc.boom(x) != x || x.odd?
      rescue ArgumentError => e
        bad += 1 unless x.odd? && e.message == "boom #{x}"
      end
    end
    [now - t0, bad]
  end
end.map(&:value)
slow = slow.value
warn "slow #{(slow * 1000).round} ms, fast #{fast.map { |f| (f[0] * 1000).round }.inspect} ms"
puts "fast calls finished during the slow one: #{fast.all? { |f| f[0] < slow } ? "yes" : "no"}, mismatches #{fast.sum { |f| f[1] }}"

# Concurrent slow calls overlap (serially 16 x 200 ms takes at least 3.2 s, so less means overlap)
t0 = now
16.times.map { Thread.new { Conc.work(200) } }.each(&:join)
el = now - t0
warn "16 x work(200): #{(el * 1000).round} ms"
puts "16 slow calls overlapped: #{el < 3.0 ? "yes" : "no"}"

# Blocks run on the calling thread and can call the core
ok = 4.times.map do
  Thread.new do
    me = Thread.current
    20.times.all? do
      wrong = 0
      r = Conc.map_sum(10) do |i|
        wrong += 1 unless Thread.current == me
        Conc.add(i * i, 0)
      end
      r == 285 && wrong == 0
    end
  end
end.map(&:value).all?
puts "blocks on the calling threads with nested calls: #{ok ? "ok" : "NG"}"

# Shared object
counter = Counter.new
4.times.map { Thread.new { 1000.times { counter.add(1) } } }.each(&:join)
puts "shared counter: #{counter.value}"

# Procs: called within a call, they run on the calling thread; from a core Thread, on some other thread
lock = Mutex.new
on_main = 0
off_main = 0
sum = 0
Conc.on(lambda do |x|
  v = Conc.add(x, 0)
  lock.synchronize do
    Thread.current == Thread.main ? on_main += 1 : off_main += 1
    sum += v
  end
end)
Conc.emit(5)
Conc.emit_later(30, 7)
2000.times do
  break if Conc.fired >= 1
  sleep 0.001
end
lock.synchronize { puts "procs: on the calling thread #{on_main}, from a core thread #{off_main}, sum #{sum}" }
