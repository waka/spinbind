# concurrent（ホストからの呼び出しを並行に実行する）の e2e テスト用のコア。
# 呼び出しが同時に走るので、共有する状態は Mutex で守る
module Conc
  @lock = Mutex.new
  @handlers = []
  @fired = 0

  # I/O の待ちの代わり（この間もほかの呼び出しが進む）
  #: (Integer) -> Integer
  def self.work(ms)
    sleep(ms / 1000.0)
    ms
  end

  #: (Integer, Integer) -> Integer
  def self.add(a, b) = a + b

  #: (Integer) -> Integer
  def self.boom(x)
    raise ArgumentError, "boom #{x}" if x.odd?
    x
  end

  # ブロックは呼び出したホストのスレッドで動く
  #: (Integer) { (Integer) -> Integer } -> Integer
  def self.map_sum(n)
    t = 0
    i = 0
    while i < n
      t += yield(i)
      i += 1
    end
    t
  end

  # ブロックを呼ぶ合間に待つ（その間もほかの呼び出しが進む）
  #: (Integer, Integer) { (Integer) -> void } -> Integer
  def self.slow_each(n, ms)
    i = 0
    while i < n
      sleep(ms / 1000.0)
      yield(i)
      i += 1
    end
    n
  end

  #: (^(Integer) -> void) -> Integer
  def self.on(handler)
    @lock.synchronize do
      @handlers << handler
      @handlers.length
    end
  end

  # 呼び出しの中で Proc を呼ぶ（呼び出したホストのスレッドで動く）
  #: (Integer) -> Integer
  def self.emit(x)
    hs = @lock.synchronize { @handlers.dup }
    hs.each { |h| h.call(x) }
    hs.length
  end

  # コアの Thread から、後で Proc を呼ぶ
  #: (Integer, Integer) -> Integer
  def self.emit_later(ms, x)
    Thread.new do
      sleep(ms / 1000.0)
      hs = @lock.synchronize { @handlers.dup }
      hs.each { |h| h.call(x) }
      @lock.synchronize { @fired += 1 }
    end
    0
  end

  #: () -> Integer
  def self.fired = @lock.synchronize { @fired }
end

# 複数のスレッドから同時に使うオブジェクト（中を Mutex で守る）
class Counter
  #: () -> void
  def initialize
    @n = 0
    @m = Mutex.new
  end

  #: (Integer) -> Integer
  def add(k) = @m.synchronize { @n += k }

  #: () -> Integer
  def value = @m.synchronize { @n }
end
