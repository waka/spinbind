# Extracts definition info for exported methods from spinel --emit-types JSON.
#
# A DefNode record carries location (file, line), owner/singleton and the inferred
# signature. We take location and signature only; nilability (`?`) is read by the
# caller from the `#:` annotation, because the JSON signature drops `?` and never
# marks String params nullable.
require "json"

module Spinbind
  class DefInfo
    attr_reader :file, :line, :signature, :params   # params: param names, when known

    def initialize(file, line, signature, params = [])
      @file = file
      @line = line
      @signature = signature
      @params = params
    end
  end

  module EmitTypes
    # Collects DefInfo for the `def self.` methods named in wanted ("Mod.meth" list).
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
