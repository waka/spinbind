# すべての型の組み合わせを通すための e2e 用コア
module Kinds
  @count = 0

  #: (bool) -> bool
  def self.flip(b) = b ? false : true

  #: (String?) -> String?
  def self.echo_opt(s) = s

  #: (Array[Integer]?) -> Integer
  def self.count_opt(a) = a.nil? ? -1 : a.length

  #: (Array[String]) -> Array[String]
  def self.upcase_all(a) = a.map { |s| s.upcase }

  #: (Array[Float]) -> Array[Float]
  def self.doubles(a) = a.map { |x| x * 2.0 }

  #: (Hash[String, Integer]) -> Integer
  def self.hsum(h)
    t = 0
    h.each { |_k, v| t += v }
    t
  end

  #: (Hash[String, String]) -> Hash[String, String]
  def self.swap(h)
    r = {}
    h.each { |k, v| r[v] = k }
    r
  end

  #: (Hash[Integer, Integer]) -> Hash[Integer, Integer]
  def self.squares(h)
    r = {}
    h.each { |k, v| r[k] = v * v }
    r
  end

  #: (Hash[Integer, String]) -> Hash[Integer, String]
  def self.tag(h)
    r = {}
    h.each { |k, v| r[k * 10] = "<" + v + ">" }
    r
  end

  #: (Hash[String, Integer]?) -> Integer
  def self.hsum_opt(h) = h.nil? ? -1 : hsum(h)

  #: (Array[String]?) -> Integer
  def self.count_strs(a) = a.nil? ? -1 : a.length

  #: (Float?) -> Float
  def self.or_zero(x) = x.nil? ? 0.0 : x

  #: () -> void
  def self.bump
    @count += 1
    nil
  end

  # モジュールのインスタンス変数は nil になりうるので Integer? になる
  #: () -> Integer?
  def self.bumped = @count

  #: (String) -> Array[String]?
  def self.split_opt(s) = s.empty? ? nil : s.split(",")

  #: (Integer) -> Hash[String, Integer]?
  def self.counts_opt(n)
    return nil if n < 0
    r = {}
    r["n"] = n
    r
  end

  # UTF-8 として不正なバイト列を返す
  #: () -> String
  def self.binary = "\xff\xfe".b

  # nil を要素に含む配列（RBS とは食い違う値）
  #: () -> Array[Integer]
  def self.nil_elem = [1, nil, 3].compact.length == 2 ? [1, 2] : [0]

  # 生成コードのローカル変数（out / err / rc）と同じ名前の引数が、隠されずに届く
  #: (Integer, String, Array[String]) -> Integer
  def self.shadow(out, err, rc) = out * 100 + err.length * 10 + rc.length

  # UTF-8 として不正なキーを持つ Hash（ホスト側でキーの変換に失敗する。値の領域も解放されること）
  #: () -> Hash[String, String]
  def self.bad_key
    h = {}
    h["\xff".b] = "v"
    h
  end
end
