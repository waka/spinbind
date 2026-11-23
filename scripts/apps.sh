# scripts/e2e.sh と scripts/export-windows-check.sh が読み込む、Windows で動かすアプリの一覧。
# テスト用のコアやアプリを足すときは、ここに書く（パスはリポジトリの直下から）

# 生成されたバインディング（その下の csharp / rust / native/win-x64 を Windows へコピーする）
WIN_BINDINGS="examples/bindings test/e2e/kinds_core/bindings test/e2e/objs_core/bindings test/e2e/thr_core/bindings test/e2e/inh_core/bindings test/e2e/blk_core/bindings test/e2e/blkt_core/bindings test/e2e/cb_core/bindings test/e2e/cbt_core/bindings test/e2e/conc_core/bindings"
# Windows の cargo（msvc ターゲット）で実行する Rust のアプリ
WIN_RUST_APPS="examples/app/rust test/e2e/kinds_rust test/e2e/objs_rust test/e2e/thr_rust test/e2e/inh_rust test/e2e/blk_rust test/e2e/blkt_rust test/e2e/cb_rust test/e2e/cbt_rust test/e2e/conc_rust"
# dotnet で実行する C# のアプリ
CSHARP_APPS="examples/app/csharp test/e2e/kinds_csharp test/e2e/objs_csharp test/e2e/thr_csharp test/e2e/inh_csharp test/e2e/blk_csharp test/e2e/blkt_csharp test/e2e/cb_csharp test/e2e/cbt_csharp test/e2e/conc_csharp"
# swift run で実行する Swift のアプリ（Linux。Windows には持っていかない）
SWIFT_APPS="examples/app/swift test/e2e/kinds_swift test/e2e/objs_swift test/e2e/inh_swift test/e2e/thr_swift test/e2e/blk_swift test/e2e/blkt_swift test/e2e/cb_swift test/e2e/cbt_swift test/e2e/conc_swift"
# cargo run で実行する Linux の Rust のアプリ（Windows で動かすものと同じ）
RUST_APPS="$WIN_RUST_APPS"
# ruby で実行する Ruby のアプリ（Linux と macOS。main.rb を、対応するコアの bindings/ruby/lib を -I に付けて実行する）
RUBY_APPS="examples/app/ruby test/e2e/kinds_ruby test/e2e/objs_ruby test/e2e/inh_ruby test/e2e/thr_ruby test/e2e/blk_ruby test/e2e/blkt_ruby test/e2e/cb_ruby test/e2e/cbt_ruby test/e2e/conc_ruby"
