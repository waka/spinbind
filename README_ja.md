# spinbind

[Spinel](https://github.com/matz/spinel)（Ruby の AOT コンパイラ）で書いたロジックを、Rust / C# / Swift / Ruby から使いやすく呼び出すためのバインディング生成ツールです。

`spin.toml` に公開したいメソッドを書いて `spin run spinbind` を実行すると、次のものがまとめて生成されます。

- ネイティブライブラリ（Linux: `.so` / `.a`、Windows: `.dll`、macOS: `.dylib` / `.a`、iOS: `.a`）
- Rust の crate
- C# のプロジェクト
- Swift のパッケージ（SwiftPM. Linux・macOS・iOS）
- Ruby の gem（CRuby から ffi gem で呼ぶ）

spinbind 自身は CRuby を使わず、Spinel でコンパイルされて動きます。