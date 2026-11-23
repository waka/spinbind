# 保存して後で呼ぶ Proc を Ruby の Proc で通す e2e テスト（test/e2e/cb_core）。
# - Proc（lambda・Method なども）はコアが保存し、後の呼び出しの中から呼ばれる
# - Proc の例外は、Proc を呼んだ呼び出しの例外になる（組み込みの例外クラスはそのクラス、それ以外は SpinelError）
# - 再入（Proc の中からコアを呼ぶ）、文字列・オブジェクトの受け渡し、nil 許容
# - コアが手放すと（GC で回収されると）、生成物の内部の表から消える
# - Proc を返すメソッド: call / [] / to_proc で呼ぶ
require "cb"

include CbCore

class Rejected < StandardError; end

# 名前を付けた Proc（表に残っているものを名前で見る）
NAMES = {}.compare_by_identity
def named(name, f)
  NAMES[f] = name
  f
end

def kept_names
  CbCore::Spb.instance_variable_get(:@kept).values.map { |cb, _| NAMES[cb.instance_variable_get(:@f)] || "?" }.sort
end

sums = { "a" => 0, "b" => 0 }
handler = ->(name) { named(name, ->(x) { raise ArgumentError, "rejected by the host" if x == 99; sums[name] += x; puts "#{name} got #{x}" }) }
Bus.on(handler.("a"))
puts "handlers #{Bus.on(handler.("b"))}"
Bus.emit(3)
Bus.emit(4)
puts "sums #{sums["a"]} #{sums["b"]}"

# Proc の例外（組み込みの例外クラスはそのクラス）
begin
  Bus.emit(99)
rescue ArgumentError => e
  puts "#{e.class}: #{e.message}"
end

# 戻り値のある Proc と、Proc の中からの再入
Bus.set_fn(named("fn", ->(x) { x + 1 }))
puts "apply #{Bus.apply(4)}"
Bus.on(named("reenter", ->(x) { puts "reenter got #{x}, apply gave #{Bus.apply(x)}" }))
Bus.emit(5)

# 文字列を受け取って返す Proc（Method も渡せる）
def angle(s) = "<#{s}>"
Bus.set_fmt(named("fmt", method(:angle)))
puts "format #{Bus.format("hi")}"

# オブジェクトを受け取る Proc
Bus.set_filter(named("filter", ->(it) { it.name.start_with?("a") }))
puts "count #{Bus.count(["apple", "bob", "avocado"])}"

# ホストにしか無い例外クラスは SpinelError（class_name に元のクラス名）
Bus.set_fn(named("fn2", ->(x) { raise Rejected, "rejected by the host" if x < 0; x }))
begin
  Bus.apply(-1)
rescue CbCore::SpinelError => e
  puts "SpinelError #{e.class_name}: #{e.message}"
end
puts "apply #{Bus.apply(2)}"
# 戻り値の型の誤りは TypeError
Bus.set_fn(named("fn3", ->(x) { "not an integer" }))
begin
  Bus.apply(1)
rescue TypeError => e
  puts "TypeError: #{e.message}"
end
Bus.set_fn(named("fn4", ->(x) { x * 10 }))

# nil 許容の Proc
Bus.set_hook(named("hook", ->(s) { puts "hook got #{s}" }))
puts "fired #{Bus.fire_hook("x")}"
Bus.set_hook(nil)
puts "fired #{Bus.fire_hook("y")}"
begin
  Bus.set_fn(nil)
rescue TypeError => e
  puts "set_fn(nil): #{e.message}"
end

# Proc を返すメソッド
add5 = Maker.adder(5)
puts "adder #{add5.call(10)} #{add5.(1)} #{add5[2]} #{[1, 2].map(&add5).inspect}"
apple = Item.new("apple")
puts "labeler #{Maker.labeler("item:").call(apple, 3)}"
cnt = Maker.counter
cnt.call("abc")
cnt.call("de")
puts "counter #{Maker.calls}"
may = Maker.maybe(true)
none = Maker.maybe(false)
puts "maybe #{may.call(4)}, none is #{none.nil? ? "nil" : "not nil"}"
# インスタンスメソッドが返す Proc（self を閉じ込める）。別のスレッドからも呼べる
greet = apple.greeter
puts "greeter #{Thread.new { greet.call("hello") }.value}"
# ホストが渡した Proc がそのまま返ってくる
Maker.keep(named("keep", ->(x) { x + 1 }))
puts "kept #{Maker.kept.call(41)}"

# new で渡した Proc と、インスタンスメソッドでの差し替え
btn = Button.new("ok", named("click1", ->(label, n) { puts "click1: #{label} clicked #{n}" }))
btn.click
btn.on_click(named("click2", ->(label, n) { puts "click2: #{label} clicked #{n}" }))
btn.click

puts "kept before clear #{kept_names.inspect}"
# コアが手放すと表から消える（Button が持つ click2 と、Maker.keep の keep は残る）
puts "cleared #{Bus.clear}"
puts "kept after clear #{kept_names.inspect}"
puts "exit"
