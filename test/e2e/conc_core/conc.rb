# Core for the concurrent e2e test (host calls run in parallel).
# Calls run at the same time, so shared state is guarded by a Mutex
module Conc
  @lock = Mutex.new
  @handlers = []
  @fired = 0

  # Stands in for an I/O wait (other calls make progress meanwhile)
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

  # The block runs on the calling host thread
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

  # Waits between block calls (other calls make progress meanwhile)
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

  # Calls the Proc within the call (runs on the calling host thread)
  #: (Integer) -> Integer
  def self.emit(x)
    hs = @lock.synchronize { @handlers.dup }
    hs.each { |h| h.call(x) }
    hs.length
  end

  # Calls the Proc later from a core Thread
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

# Object used from several threads at once (guarded by a Mutex)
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
