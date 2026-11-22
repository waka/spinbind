# スレッドを使うコアで、保存して後で呼ぶ Proc を通す e2e 用コア。
# 保存した Proc は、ホストの呼び出しの中からも、コアの Thread からも呼ばれる
module Cbt
  @m = Mutex.new
  @handlers = []
  @finished = 0
  # スレッドを使うコアにする（常駐スレッド）
  @t = Thread.new { 0 }

  #: (^(Integer) -> void) -> Integer
  def self.on(handler) = @m.synchronize { @handlers << handler; @handlers.length }

  # ホストの呼び出しの中で、保存した Proc を呼ぶ
  #: (Integer) -> Integer
  def self.emit(x)
    hs = @m.synchronize { @handlers.dup }
    hs.each { |h| h.call(x) }
    hs.length
  end

  # コアの Thread から、保存した Proc を呼ぶ。すぐ返る（終わったかは finished で分かる）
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
