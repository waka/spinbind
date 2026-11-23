# スレッドを使うコアで、ブロックを Ruby のブロックで通す e2e テスト（test/e2e/blkt_core）。
# - ブロックは呼び出したスレッドで動く
# - ブロックの中からコアを呼べる。さらにブロックを渡して呼べる（入れ子）
# - 複数のスレッドから同時にブロックを渡して呼べる
require "blkt"

include BlktCore

def run(base, nest)
  me = Thread.current
  wrong = false
  inner = 0
  r = Blkt.each_n(4) do |i|
    wrong = true unless Thread.current == me
    if nest
      Blkt.each_n(3) do |j|
        wrong = true unless Thread.current == me
        inner += j
        j
      end
    end
    Blkt.add(base, i)
  end
  [r, wrong, inner]
end

r, wrong, inner = run(100, true)
puts "each_n: #{r}, inner #{inner}, block ran on the calling thread: #{wrong ? "no" : "yes"}"
ok = 4.times.map do |t|
  Thread.new do
    200.times.all? do |k|
      r, wrong, inner = run(t * 1000, k.odd?)
      r == t * 1000 * 4 + 6 && !wrong && inner == (k % 2) * 3 * 4
    end
  end
end.map(&:value)
puts "hosts: #{ok.all? ? "ok" : "NG"}"
