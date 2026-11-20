# スレッドを使うコア。spinbind の shim がディスパッチスレッド方式になることを確かめる。

# 複数のスレッドから共有されるオブジェクト（排他は Ruby の Mutex で行う）
class Tally
  #: () -> void
  def initialize
    @n = 0
    @m = Mutex.new
  end

  #: (Integer) -> Integer
  def bump(k) = @m.synchronize { @n += k }

  #: () -> Integer
  def value = @m.synchronize { @n }
end

module Thr
  @m = Mutex.new
  @churned = 0
  @ticks = 0
  # init の中で常駐スレッドを始める（呼び出しが無くても動き続ける）
  @ticker = Thread.new do
    loop do
      @m.synchronize { @ticks += 1 }
      sleep 0.001
    end
  end

  #: (Integer, Integer) -> Integer
  def self.add(a, b) = a + b

  # 裏のスレッドで割り当てを繰り返して GC を起こす。すぐ返る
  #: (Integer, Tally) -> Integer
  def self.churn(n, tally)
    Thread.new do
      i = 0
      keep = []
      while i < n
        s = "x" * 64 + i.to_s
        keep << s
        keep = [] if keep.size > 1000
        tally.bump(1)
        @m.synchronize { @churned += 1 }
        i += 1
      end
    end
    0
  end

  #: () -> Integer
  def self.churned = @m.synchronize { @churned }

  #: () -> Integer
  def self.ticks = @m.synchronize { @ticks }

  #: () -> Integer
  def self.gc_count = GC.count

  #: (String) -> String
  def self.fail(msg) = raise(ArgumentError, msg)
end
