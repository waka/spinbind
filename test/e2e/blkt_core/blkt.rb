# スレッドを使うコアでブロックを通す e2e 用コア（ブロックはディスパッチスレッドの上で呼ばれる）
module Blkt
  @m = Mutex.new
  @n = 0
  # スレッドを使うコアにする（常駐スレッド）
  @t = Thread.new { 0 }

  #: (Integer, Integer) -> Integer
  def self.add(a, b) = @m.synchronize { @n += 1; a + b }

  # 裏のスレッドで割り当てを繰り返して GC を起こす。すぐ返る
  #: (Integer) -> Integer
  def self.churn(n)
    @c = 0
    Thread.new do
      i = 0
      keep = []
      while i < n
        keep << ("x" * 64 + i.to_s)
        keep = [] if keep.size > 1000
        @m.synchronize { @c += 1 }
        i += 1
      end
    end
    0
  end

  #: () -> Integer
  def self.churned = @m.synchronize { @c }

  #: () -> Integer
  def self.gc_count = GC.count

  #: (Integer) { (Integer) -> Integer } -> Integer
  def self.each_n(n)
    s = 0
    n.times { |i| s += yield(i) }
    s
  end
end
