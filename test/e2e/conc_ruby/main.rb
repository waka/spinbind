# concurrent（ホストからの呼び出しを並行に実行する）を Ruby から確かめる e2e テスト（test/e2e/conc_core）。
# 呼び出しの間は GVL を外すので、Ruby のスレッドからの呼び出しも並行に進む。
# 時間は環境で変わるので、標準出力には判定だけを出す（実際の時間は標準エラー）
require "conc"

include ConcCore

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

puts "add: #{Conc.add(40, 2)}"

# 遅い呼び出しの最中に、ほかの呼び出しが先に終わる（例外も混ざらない）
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

# 同時の遅い呼び出しが重なって進む（1 本ずつなら 16 x 200 ms で必ず 3.2 秒以上かかるので、それより短ければ重なっている）
t0 = now
16.times.map { Thread.new { Conc.work(200) } }.each(&:join)
el = now - t0
warn "16 x work(200): #{(el * 1000).round} ms"
puts "16 slow calls overlapped: #{el < 3.0 ? "yes" : "no"}"

# ブロックは呼び出したスレッドで動き、中からコアを呼べる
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

# 共有するオブジェクト
counter = Counter.new
4.times.map { Thread.new { 1000.times { counter.add(1) } } }.each(&:join)
puts "shared counter: #{counter.value}"

# Proc: 呼び出しの中なら呼び出したスレッド、コアの Thread からならそれ以外のスレッド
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
