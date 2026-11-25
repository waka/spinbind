# e2e test calling the threaded core (test/e2e/thr_core) from Ruby.
# - Callable from several Ruby threads at once (including copying and releasing object references)
# - Calls keep going while a background Thread allocates heavily and triggers GC
# - Threads keep running after the call returns (including the one started in init)
require "thr"

include ThrCore

hosts = 4
calls = 20_000
churn = 300_000

tally = Tally.new
puts "churn returned #{Thr.churn(churn, tally)}"

ok = hosts.times.map do |t|
  Thread.new do
    good = true
    id = t * 1_000_000
    calls.times do |i|
      good = false if Thr.add(i, id) != i + id
      # Use the object from another thread
      tally.bump(1) if i % 100 == 0
    end
    good
  end
end.map(&:value)
puts "hosts: #{hosts} threads x #{calls} calls #{ok.all? ? "ok" : "NG"}"

deadline = Time.now + 60
while Thr.churned < churn
  if Time.now > deadline
    puts "churn did not finish"
    break
  end
  sleep 0.005
end
puts "churned #{Thr.churned}"
puts "tally #{tally.value}"
puts "gc ran: #{Thr.gc_count > 0 ? "yes" : "no"}"

t0 = Thr.ticks
sleep 0.1
t1 = Thr.ticks
puts "ticker advances: #{t1 > t0 ? "yes" : "no"}"

begin
  Thr.fail("boom")
  puts "unexpected ok"
rescue ArgumentError => e
  puts "fail: #{e.class}: #{e.message}"
end
