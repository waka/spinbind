# Threaded core. Checks that the spinbind shim uses the dispatch-thread model.

# Object shared by several threads (locked with a Ruby Mutex)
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
  # Starts a resident thread in init (keeps running with no calls)
  @ticker = Thread.new do
    loop do
      @m.synchronize { @ticks += 1 }
      sleep 0.001
    end
  end

  #: (Integer, Integer) -> Integer
  def self.add(a, b) = a + b

  # Allocates repeatedly on a background thread to trigger GC. Returns at once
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
