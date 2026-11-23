# スレッドを使うコア（test/e2e/thr_core）を Ruby から呼ぶ e2e テスト。
# - 複数の Ruby のスレッドから同時に呼べる（オブジェクトの参照の複製と解放も含む）
# - 裏の Thread が割り当てを繰り返して GC を起こしている間も、呼び出しが止まらない
# - 呼び出しから戻った後も Thread が動き続ける（init で起こした Thread も）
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
      # オブジェクトを別のスレッドから使う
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
