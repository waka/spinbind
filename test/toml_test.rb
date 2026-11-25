# Tests for the minimal TOML parser
require "spinbind"

t = Spinbind::Toml.parse(<<TOML)
# a comment
[package]
name = "hoge_core"   # a trailing comment
version = '0.1.0'

[dependencies]
spinbind = { path = "../.." }

[[build]]
command = "make"

[spinbind]
entries = [
  "Hoge.add",  # a comment inside an array
  "Hoge.greet",
]
out = "../bin#dir"
esc = "a\\"b"

[spinbind.rust]
crate = "hoge_core"
TOML

puts t.get("package", "name")
puts t.get("package", "version")
puts t.get_array("spinbind", "entries").join(",")
puts t.get("spinbind", "out")
puts t.get("spinbind", "esc")
puts t.get("spinbind.rust", "crate")
puts t.get("build", "command") == "" ? "array-table skipped" : "array-table leaked"
puts t.table?("spinbind.rust")
puts t.keys("spinbind").sort.join(",")
puts t.get("nope", "x") == "" ? "missing ok" : "missing ng"
puts [t.scalar?("spinbind", "out"), t.array?("spinbind", "out"), t.scalar?("spinbind", "entries"), t.array?("spinbind", "entries")].join(",")

begin
  Spinbind::Toml.parse("[a]\nx = \"open\n")
rescue Spinbind::Error => e
  puts "error: " + e.message
end
