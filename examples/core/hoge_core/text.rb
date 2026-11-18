module Hoge
  #: (Array[String]) -> Array[Integer]
  def self.lengths(words) = words.map { |w| w.length }

  #: (String) -> Hash[String, Integer]
  def self.word_count(text)
    h = {}
    text.split(" ").each { |w| h[w] = (h[w] || 0) + 1 }
    h
  end
end
