# spinbind

[Spinel](https://github.com/matz/spinel)（Ruby の AOT コンパイラ）で書いたコアを、Rust / C# から呼べるようにするバインディング生成ツールです。

`spin.toml` に公開したいメソッドを書いて `spin run spinbind` を実行すると、次のものがまとめて生成されます。

- ネイティブライブラリ（Linux: `.so` / `.a`、Windows: `.dll`）
- Rust のクレート
- C# のプロジェクト

CRuby は使いません。spinbind 自身も Spinel でコンパイルされて動きます。

```
your-project/
  core/                  ← Spinel で書いたコア（spin パッケージ）
    spin.toml            ← [spinbind] セクションを書く
    hoge_core.rb
    hoge_core/*.rb
    bin/spinbind.rb      ← 2 行のラッパー
  bindings/              ← 生成される
    native/
    rust/
    csharp/
  app/
    rust/                ← bindings/rust をパス依存で使う
    csharp/              ← bindings/csharp をプロジェクト参照で使う
```

## 必要なもの

| 用途 | 必要なもの |
|---|---|
| 必須 | Spinel（`spinel` と `spin`）、C コンパイラ（`cc`）、`objcopy` / `ar`（binutils） |
| 必須 | Spinel の PIC 版ランタイム（Spinel のソースで `make runtime-pic`） |
| Windows 用 DLL | mingw-w64（`sudo apt install --no-install-recommends gcc-mingw-w64-x86-64-posix`）、`make`、Spinel のソース（git リポジトリ） |
| Rust から使う | Rust（cargo） |
| C# から使う | .NET 8 SDK |

## セットアップ

### 1. コアに spinbind を依存として追加する

```toml
# core/spin.toml
[dependencies]
spinbind = { git = "https://github.com/waka/spinbind" }   # または { path = "../spinbind" }
```

### 2. `bin/spinbind.rb` を置く

```ruby
# core/bin/spinbind.rb
require "spinbind"
Spinbind.run(ARGV)
```

spin には依存パッケージの実行ファイルを直接動かす仕組みがありません。そのため、コア側の `bin/` から呼び出す形にしています。

### 3. `[spinbind]` セクションを書く

```toml
[spinbind]
entries = ["Hoge.add", "Hoge.greet"]
out = "../bindings"
targets = ["rust", "csharp"]
platforms = ["linux", "windows"]

[spinbind.rust]
crate = "hoge_core"

[spinbind.csharp]
namespace = "HogeCore"
```

### 4. 公開するメソッドに inline RBS を書く

```ruby
# core/hoge_core.rb
module Hoge
  #: (Integer, Integer) -> Integer
  def self.add(a, b) = a + b

  #: (String) -> String
  def self.greet(name) = "Hello, " + name + "!"
end
```

### 5. 生成する

```sh
cd core
spin run spinbind
```

## コマンド

```
spin run spinbind [-- OPTIONS]
```

`spin run` に渡す引数は、`--` の後ろに書きます（例: `spin run spinbind -- --dump-ir`）。

| オプション | 意味 |
|---|---|
| （なし） | 解析し、ネイティブライブラリと `targets` のバインディングを生成する |
| `--dump-ir` | 解析結果（各メソッドの引数・戻り値の型、C の型、注釈の場所）を表示する。生成も行う |
| `--no-build` | 解析だけ行う。ネイティブライブラリもバインディングも生成しない。`--dump-ir` と組み合わせて型の確認に使う |
| `-h`, `--help` | ヘルプを表示する |

カレントディレクトリから上へたどって `spin.toml` を探すので、コアの中ならどこで実行しても構いません。

### 環境変数

| 変数 | 意味 |
|---|---|
| `SPINEL_PATH` | `spinel` の実行ファイル、またはそれを含むディレクトリ（`bin/` を含むチェックアウトでも可）。未指定なら `PATH` から探す。`spin` は `spinel` と同じディレクトリから探す |
| `SPINEL_HDR_DIR` | Spinel ランタイムの `lib` ディレクトリ。未指定なら `spinel` の位置からたどる |
| `CC` | Linux 向けの C コンパイラ（既定: `cc`） |
| `SPINBIND_MINGW_CC` | Windows 向けの C コンパイラ（既定: `x86_64-w64-mingw32-gcc-posix`） |
| `SPINEL_WINDOWS_RUNTIME_DIR` | Windows 用にクロスビルドした Spinel のディレクトリ。未指定なら自動でビルドしてキャッシュする（後述） |
| `XDG_CACHE_HOME` | キャッシュの場所（既定: `~/.cache`） |
| `SPINBIND_VERBOSE` | 空でなければ、実行する外部コマンドを表示する |

## `[spinbind]` の設定

| キー | 既定値 | 意味 |
|---|---|---|
| `entries` | （必須） | 公開するメソッド。`"Module.method"` の形で並べる（`spin ext` の `[ext] entries` と同じ書式）。対象は `def self.xxx` だけ |
| `entry` | `"<package name>.rb"` | spinel に渡す入口ファイル。公開するメソッドがすべて `require` で届く必要がある |
| `out` | `"bindings"` | 出力先ディレクトリ（`spin.toml` からの相対パス） |
| `targets` | `["rust", "csharp"]` | 生成するバインディング |
| `platforms` | `["linux"]` | ネイティブライブラリを作るプラットフォーム（`"linux"` / `"windows"`） |
| `lib` | package name | ネイティブライブラリ名（`lib<lib>.so`、`<lib>.dll`）と、C の関数名の接頭辞（`spb_<lib>_`） |

| キー | 既定値 | 意味 |
|---|---|---|
| `[spinbind.rust] crate` | package name | 生成する Rust のクレート名。`core` / `std` / `alloc` / `proc_macro` / `test` は使えない |
| `[spinbind.csharp] namespace` | package name の PascalCase | 生成する C# の名前空間 |

spin 自体は `[spinbind]` セクションを読まずに無視するので、`spin build` や `spin test` には影響しません。

## 型の対応

公開するメソッドには inline RBS（`#: (引数の型) -> 戻り値の型`）が必須です。注釈は `def` の直前のコメント行に書いてください。

| RBS | Rust 引数 | Rust 戻り値 | C# 引数 | C# 戻り値 |
|---|---|---|---|---|
| `Integer` | `i64` | `i64` | `long` | `long` |
| `Float` | `f64` | `f64` | `double` | `double` |
| `bool` | `bool` | `bool` | `bool` | `bool` |
| `String` | `&str` | `String` | `string` | `string` |
| `Array[Integer]` | `&[i64]` | `Vec<i64>` | `long[]` | `long[]` |
| `Array[Float]` | `&[f64]` | `Vec<f64>` | `double[]` | `double[]` |
| `Array[String]` | `&[S]`（`S: AsRef<str>`） | `Vec<String>` | `IReadOnlyList<string>` | `string[]` |
| `Hash[String, Integer]` | `impl IntoIterator<Item = (K, V)>` | `HashMap<String, i64>` | `IEnumerable<KeyValuePair<string, long>>` | `Dictionary<string, long>` |
| `Hash[String, String]` | 同上 | `HashMap<String, String>` | 同上 | `Dictionary<string, string>` |
| `Hash[Integer, Integer]` | 同上 | `HashMap<i64, i64>` | 同上 | `Dictionary<long, long>` |
| `Hash[Integer, String]` | 同上 | `HashMap<i64, String>` | 同上 | `Dictionary<long, string>` |
| `void`（戻り値のみ） | — | `()` | — | `void` |
| `T?`（`bool` 以外） | `Option<T>`（※） | `Option<T>` | `T?` | `T?` |

※ Rust で nil 許容の `Array[String]` と Hash の引数は、`Option<&dyn StrList>` や `Option<&dyn StrIntMap>` などになります。`None` は型注釈なしで渡せ、`Some(&...)` には `Vec`、配列、スライス、`HashMap`、`BTreeMap` などをそのまま渡せます。

- 値はすべて境界でコピーされます。ホスト側が Spinel のオブジェクトを保持することはありません。
- String は UTF-8 として受け渡します。Ruby から UTF-8 として不正なバイト列が返った場合は、`EncodingError` になります。
- Hash のキーは C 文字列として渡るので、NUL 文字を含むキーは扱えません。
- 上の表にない型はエラーになります。対応していないのは、Symbol、ネストした配列、`Hash[String, Float]`、オブジェクト、ブロックなどです。

### エラーになる例

spinbind は、公開できないメソッドをまとめて報告します。

```
spinbind: エクスポートできないメソッドがあります:
  E.noann: inline RBS 注釈がありません（spinel の推論では `#: (untyped, untyped) -> untyped`。nil を返しうるなら `?` を付けて def の直前に書いてください）
  E.badtype (core.rb:5) の引数 s: 型 `Symbol` はエクスポートできません（対応: ...）
  E.two (core.rb:13): RBS の引数は 2 個ですが、メソッドは 1 個です
  Kinds.bumped (kinds.rb:60) の戻り値: RBS は `Integer` ですが、spinel のコンパイル結果は `sp_oint` です
```

最後の例は、Spinel の推論で nil になりうると判断された値です（モジュールのインスタンス変数など）。注釈を `Integer?` に変えるか、nil にならない書き方にしてください。

## 生成されるもの

```
bindings/
  native/
    <lib>.h                   平坦な C ABI のヘッダ（全プラットフォーム共通）
    linux-x64/
      lib<lib>.so             共有ライブラリ（C# など、実行時に読み込む用途）
      lib<lib>.a              静的ライブラリ（Rust 用。ランタイム込み）
      <lib>.libs              静的リンクするときに追加が必要なライブラリ（"-lm" など）
    win-x64/
      <lib>.dll               Windows 用 DLL
      lib<lib>.dll.a          DLL のインポートライブラリ（mingw でリンクするとき用）
  rust/
    Cargo.toml  build.rs  src/lib.rs
  csharp/
    <namespace>.csproj  Native.g.cs  <Module>.g.cs
```

中間生成物（spinel が出力した C、shim の C、オブジェクトファイル）は `core/build/spinbind/` に置かれます。`spin clean` で消えます。

### Rust

```toml
# app/rust/Cargo.toml
[dependencies]
hoge_core = { path = "../../bindings/rust" }
```

```rust
use hoge_core::hoge;

fn main() -> Result<(), hoge_core::Error> {
    let n = hoge::add(40, 2)?;                       // Hoge.add
    let s = hoge::greet("Rust")?;                    // Hoge.greet
    let i: Option<i64> = hoge::find_index(&[5, 7, 9], 9)?;
    let b = hoge::is_positive(-3)?;                  // Hoge.positive?
    match hoge::check(0) {
        Err(e) => println!("{}: {}", e.class, e.message),   // Ruby の raise
        Ok(_) => {}
    }
    Ok(())
}
```

- Ruby のモジュールごとに Rust のモジュールができます（`Hoge` は `hoge_core::hoge`）。
- メソッド名は `foo?` が `is_foo`、`foo!` が `foo_bang` になります。Rust の予約語は `r#` を付けます。
- 戻り値は `hoge_core::Result<T>`（`Error { class, message }`）です。
- Linux では静的ライブラリをリンクするので、実行時に `.so` は要りません。ネイティブライブラリの場所は、環境変数 `SPINBIND_<LIB>_NATIVE_DIR`（`<rid>` のディレクトリそのもの）で上書きできます。
- nil 許容の String 配列や Hash の引数は、`Option<&dyn ...>` で受け取ります。
  ```rust
  // test/e2e/kinds_core の例
  kinds::hsum_opt(None)?;                     // 型注釈は不要
  kinds::hsum_opt(Some(&map))?;               // HashMap / BTreeMap
  kinds::hsum_opt(Some(&[("a", 1), ("b", 2)]))?;
  kinds::count_strs(Some(&vec_of_strings))?;  // Vec<String> / [&str; N] / &[S]
  ```

### C#

```xml
<!-- app/csharp/HogeApp.csproj -->
<ItemGroup>
  <ProjectReference Include="../../bindings/csharp/HogeCore.csproj" />
</ItemGroup>
```

```csharp
using HogeCore;

long n = Hoge.Add(40, 2);
string s = Hoge.Greet("C#");
long? i = Hoge.FindIndex(new long[] { 5, 7, 9 }, 9);
bool b = Hoge.IsPositive(-3);                    // Hoge.positive?
try { Hoge.Check(0); }
catch (SpinelException e) { Console.WriteLine($"{e.ClassName}: {e.RubyMessage}"); }
```

- Ruby のモジュールごとに `public static class` ができ、メソッド名は PascalCase になります（`find_index` は `FindIndex`、`positive?` は `IsPositive`）。
- `raise` は `SpinelException`（`ClassName`、`RubyMessage`）として投げられます。
- null 非許容の引数に null を渡すと、`ArgumentNullException` になります。
- ネイティブライブラリ（`<lib>.dll` / `lib<lib>.so`）は、参照しているアプリの出力ディレクトリへ自動でコピーされます。
- 名前空間にモジュール名と同じ部分があると（`Hoge.Core` と `Hoge` など）、利用側で `Hoge.Add` が名前空間として解釈されてしまいます。spinbind はこの場合に警告を出します。

### C（ほかの言語から使う場合）

`bindings/native/<lib>.h` の関数は、すべて次の形をしています。

```c
/* 戻り値: 0 = 成功、1 = 例外（spb_err に内容） */
int32_t spb_<lib>_<module>_<method>(<引数...>, <出力...>, spb_error *spb_err);
```

- **引数**: String は `(const uint8_t *, size_t)`、配列は `(ptr, len)`、String の配列は `(ptrs, lens, len)` で渡します。Hash はキーの列と値の列、および要素数で渡します。nil 許容の引数には、末尾に `uint8_t <name>_nil` が付きます。
- **戻り値**: 出力引数 `spb_out` に書き込まれます（Hash は `spb_out_keys` と `spb_out_vals`）。nil 許容の戻り値には `spb_out_nil` が付きます。
- **解放**: 受け取った `spb_bytes` / `spb_list` の `ptr` は `spb_<lib>_free` で解放します。String の配列は1回で全体を解放できます。例外の内容は `spb_<lib>_error_free` で解放します。
- **スレッド**: 呼び出しはライブラリ内部で直列化されるので、どのスレッドから呼んでも構いません。初期化（コアのトップレベルの実行）は、最初の呼び出しのときに自動で行われます。

## Windows 用 DLL について

`platforms = ["windows"]` を指定すると、Linux（WSL を含む）から mingw-w64 でクロスビルドします。

- **初回のランタイムビルド**: Windows 用の Spinel ランタイムを、初回だけ自動でビルドします（数十秒）。Spinel のソースを作業ツリーに触れずに展開してビルドし（未コミットの変更も含みます）、`~/.cache/spinbind/spinel-windows/` にキャッシュします。Spinel のリビジョンが変わると作り直します。
- **依存 DLL**: DLL が依存するのは Windows 標準の DLL（UCRT を含む）だけです。
- **公開シンボル**: 公開するのは `spb_<lib>_*` だけです。

## 制限事項

- 公開できるのは、トップレベルのモジュールの `def self.xxx` だけです（`A::B.m` は spinel の `--ext-entry` が対応していません）。
- 省略可能引数、可変長引数、キーワード引数、ブロックを取るメソッドは公開できません。
- 引数を破壊的に変更するメソッドは、spinel がコンパイルを拒否します（値はコピーで渡るので、変更しても呼び出し側には届きません）。
- スレッドを使うコア、および C を同梱する spin パッケージ（`[package] sources`）には、まだ対応していません。
- macOS は未対応です。
- オブジェクトの受け渡し（`--ext-class`）は未対応です。

## 開発

```sh
# ユニットテスト（spin test。期待出力は test/*.rb.expected）
spin test

# 結合テスト: examples/core と test/e2e/kinds_core から生成し、
# C（.so / .a / Windows DLL）・Rust・C# のアプリで期待出力と比較する
SPINEL_PATH=~/src/github.com/waka/spinel scripts/e2e.sh

# Windows 側で手動確認するために、C# のアプリと DLL をコピーする
scripts/export-csharp-check.sh /mnt/c/Users/<name>/spinbind-check
```

`scripts/e2e.sh` の Windows と C# の確認は、それぞれの環境があるときだけ実行されます。

- **Windows DLL**: mingw-w64 と WSL 相互運用が必要です。
- **C#**: .NET 8 SDK が必要です。WSL に無ければ、Windows 側の `dotnet.exe` を使います。

| ディレクトリ | 内容 |
|---|---|
| `spinbind/` | 本体（設定、解析、shim / Rust / C# の生成、ネイティブビルド） |
| `test/` | ユニットテスト |
| `test/e2e/` | 全種類の型を通す結合テスト用のコアとアプリ |
| `examples/` | 使用例（コア、生成物、C / Rust / C# のアプリ） |
| `scripts/` | 結合テストと補助スクリプト |
