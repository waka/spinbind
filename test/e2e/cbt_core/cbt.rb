# e2e core for stored Procs in a threaded core.
# The stored Proc is called both from within host calls and from a core Thread
module Cbt
  @m = Mutex.new
  @handlers = []
  @finished = 0
  # Make this a threaded core (resident thread)
  @t = Thread.new { 0 }

  #: (^(Integer) -> void) -> Integer
  def self.on(handler) = @m.synchronize { @handlers << handler; @handlers.length }

  # Calls the stored Proc within the host call
  #: (Integer) -> Integer
  def self.emit(x)
    hs = @m.synchronize { @handlers.dup }
    hs.each { |h| h.call(x) }
    hs.length
  end

  # Calls the stored Proc from a core Thread. Returns at once (check finished)
  #: (Integer) -> Integer
  def self.emit_async(x)
    hs = @m.synchronize { @handlers.dup }
    Thread.new do
      hs.each { |h| h.call(x) }
      @m.synchronize { @finished += 1 }
    end
    hs.length
  end

  #: () -> Integer
  def self.finished = @m.synchronize { @finished }

  #: (Integer, Integer) -> Integer
  def self.add(a, b) = a + b

  #: () -> Integer
  def self.clear
    n = @m.synchronize { k = @handlers.length; @handlers = []; k }
    GC.start
    n
  end
end
