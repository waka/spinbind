# spinel --emit-types の JSON から、エクスポートするメソッドの定義情報を取り出す。
#
# DefNode のレコードに定義場所（file, line）・所属（owner, singleton）・推論された
# シグネチャがあり、その直後に引数のレコードが続く。ここでは場所とシグネチャを取り、
# nil 許容（`?`）は呼び出し側が定義直前の `#:` 注釈から読む
# （JSON のシグネチャは `?` を落とし、String 引数には nullable が付かないため）。
require "json"

module Spinbind
  class DefInfo
    attr_reader :file, :line, :signature, :params   # params: 引数名の配列（分かる場合）

    def initialize(file, line, signature, params = [])
      @file = file
      @line = line
      @signature = signature
      @params = params
    end
  end

  module EmitTypes
    # wanted（"Mod.meth" の配列）に当たる def self. の DefInfo を集める
    def self.collect(json_text, wanted, root)
      found = {}
      doc = JSON.parse(json_text)
      doc["types"].each do |t|
        next unless t["kind"] == "DefNode" && t["singleton"] == true
        key = t["owner"].to_s + "." + t["name"].to_s
        next unless wanted.include?(key)
        file = t["file"].to_s
        file = File.expand_path(file, root) unless file.start_with?("/")
        found[key] = DefInfo.new(file, t["line"].to_i, t["signature"].to_s)
      end
      found
    end
  end
end
