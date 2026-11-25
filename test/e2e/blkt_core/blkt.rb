# e2e core for blocks in a threaded core (blocks are called on the dispatch thread)
module Blkt
  @m = Mutex.new
  @n = 0
  # Make this a threaded core (resident thread)
  @t = Thread.new { 0 }

  #: (Integer, Integer) -> Integer
  def self.add(a, b) = @m.synchronize { @n += 1; a + b }

  # Allocates repeatedly on a background thread to trigger GC. Returns at once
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
