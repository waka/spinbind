# App lists sourced by scripts/e2e.sh and scripts/export-windows-check.sh.
# Register new test cores and apps here (paths relative to the repository root)

# Generated bindings (their csharp / rust / native/win-x64 are copied to Windows)
WIN_BINDINGS="examples/bindings test/e2e/kinds_core/bindings test/e2e/objs_core/bindings test/e2e/thr_core/bindings test/e2e/inh_core/bindings test/e2e/blk_core/bindings test/e2e/blkt_core/bindings test/e2e/cb_core/bindings test/e2e/cbt_core/bindings test/e2e/conc_core/bindings"
# Rust apps run with Windows cargo (msvc target)
WIN_RUST_APPS="examples/app/rust test/e2e/kinds_rust test/e2e/objs_rust test/e2e/thr_rust test/e2e/inh_rust test/e2e/blk_rust test/e2e/blkt_rust test/e2e/cb_rust test/e2e/cbt_rust test/e2e/conc_rust"
# C# apps run with dotnet
CSHARP_APPS="examples/app/csharp test/e2e/kinds_csharp test/e2e/objs_csharp test/e2e/thr_csharp test/e2e/inh_csharp test/e2e/blk_csharp test/e2e/blkt_csharp test/e2e/cb_csharp test/e2e/cbt_csharp test/e2e/conc_csharp"
# Swift apps (Linux only; not copied to Windows)
SWIFT_APPS="examples/app/swift test/e2e/kinds_swift test/e2e/objs_swift test/e2e/inh_swift test/e2e/thr_swift test/e2e/blk_swift test/e2e/blkt_swift test/e2e/cb_swift test/e2e/cbt_swift test/e2e/conc_swift"
# Linux Rust apps (same as the Windows ones)
RUST_APPS="$WIN_RUST_APPS"
# Ruby apps (Linux and macOS): main.rb run with the matching core's bindings/ruby/lib on -I
RUBY_APPS="examples/app/ruby test/e2e/kinds_ruby test/e2e/objs_ruby test/e2e/inh_ruby test/e2e/thr_ruby test/e2e/blk_ruby test/e2e/blkt_ruby test/e2e/cb_ruby test/e2e/cbt_ruby test/e2e/conc_ruby"
