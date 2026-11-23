# スレッドを使うコアで、保存して後で呼ぶ Proc を Ruby の Proc で通す e2e テスト（test/e2e/cbt_core）。
# - ホストの呼び出しの中で呼ばれた Proc は、呼び出したスレッドで動く
# - コアの Thread から呼ばれた Proc は、ホストのどのスレッドでもないスレッドで動き（ffi gem のコールバックのスレッド）、中からコアを呼べる
# - コアが手放すと、Proc が解放される（生成物の内部の表から消える）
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
  # 中からコアを呼ぶ（コアの Thread の上からでも、ふつうの呼び出しになる）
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
