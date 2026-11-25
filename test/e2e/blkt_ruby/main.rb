# e2e test for blocks in a threaded core as Ruby blocks (test/e2e/blkt_core).
# - Blocks run on the calling thread
# - A block can call the core, and can pass another block (nesting)
# - Several threads can pass blocks at the same time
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
