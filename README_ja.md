# spinbind

[English](README.md) | 日本語 | [変更履歴（英語）](CHANGELOG.md)

[Spinel](https://github.com/matz/spinel)（Ruby の AOT コンパイラ）で書いたロジックを、Rust / C# / Swift / Ruby / Kotlin から呼べるようにするバインディング生成ツールです。

## 目次

- [spinbind の目的、できること](#spinbind-の目的できること)
- [spinbind に必要なもの](#spinbind-に必要なもの)
  - [共通](#共通)
  - [Linux のアプリで使う場合](#linux-のアプリで使う場合)
  - [macOS のアプリで使う場合](#macos-のアプリで使う場合)
  - [Windows のアプリで使う場合](#windows-のアプリで使う場合)
  - [iOS・Android のアプリで使う場合（アルファ版）](#iosandroid-のアプリで使う場合アルファ版)
  - [Rust / C# / Swift / Ruby / Kotlin / C で使う場合](#rust--c--swift--ruby--kotlin--c-で使う場合)
- [spinbind の使い方](#spinbind-の使い方)
  - [セットアップ](#セットアップ)
  - [使用例](#使用例)
  - [コマンド](#コマンド)
  - [`[spinbind]` の設定](#spinbind-の設定)
  - [型の対応](#型の対応)
  - [クラスとオブジェクト](#クラスとオブジェクト)
  - [ブロック](#ブロック)
  - [保存して後で呼ぶ Proc](#保存して後で呼ぶ-proc)
  - [スレッドを使うコア](#スレッドを使うコア)
  - [async で呼ぶ](#async-で呼ぶ)
  - [生成されるもの](#生成されるもの)
  - [各言語から使う](#各言語から使う)
- [アーキテクチャ](#アーキテクチャ)
- [spinbind の留意事項](#spinbind-の留意事項)
- [開発者向けガイド](#開発者向けガイド)
- [ライセンス](#ライセンス)

## spinbind の目的、できること

Spinel で書いた Ruby のコードは、ネイティブのコードにコンパイルされます。spinbind は、そのコード（以下「コア」）を、ほかの言語で書いたアプリからふつうのライブラリとして呼べるようにします。ロジックを Ruby で 1 回だけ書き、Linux・macOS・Windows のアプリや、iOS・Android のアプリから使う、という使い方を想定しています。

`spin.toml` に公開したいメソッドを書いて `spin run spinbind` を実行すると、次のものがまとめて生成されます。

- ネイティブライブラリ（Linux: `.so` / `.a`、Windows: `.dll`、macOS: `.dylib` / `.a`、iOS: `.a`、Android: `.so`）と、平坦な C ABI のヘッダ
- Rust の crate
- C# のプロジェクト
- Swift のパッケージ（SwiftPM。Linux・macOS・iOS）
- Ruby の gem（CRuby から ffi gem で呼ぶ）
- Kotlin のソース（JNI。Android と JVM。アルファ版）

コアとアプリの間で受け渡せるもの:

- モジュール関数（`def self.xxx`）の呼び出し。引数と戻り値は Integer / Float / bool / String / nil 許容 / 配列 / Hash
- クラスのインスタンス（`new`、インスタンスメソッド、クラスメソッド、継承）
- ブロック（呼び出しの中で使い切るもの）と、コアが保存して後で呼ぶ Proc、コアが返す Proc
- Ruby の例外（各言語の例外やエラーの値になる）
- スレッドを使うコア（`Thread` / `Mutex` / `Queue`）と、ホストからの呼び出しの並行実行（`concurrent`）
- Swift と C# の async 版の関数

iOS・Android 向けと Kotlin は**アルファ版**です（「[留意事項](#モバイル向けアルファ版)」）。

spinbind 自身は CRuby を使いません（Spinel でコンパイルされて動きます）。Ruby のバインディングは、Spinel で書いたライブラリを CRuby のアプリから使うためのものです。

プロジェクトの置き方の例:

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
    swift/<Module>/
    ruby/
    kotlin/
  app/
    rust/                ← bindings/rust をパス依存で使う
    csharp/              ← bindings/csharp をプロジェクト参照で使う
    swift/               ← bindings/swift/<Module> をパス依存で使う
    ruby/                ← bindings/ruby を Gemfile の path で使う
```

## spinbind に必要なもの

### 共通

| 必要なもの | 説明 |
|---|---|
| Spinel（`spinel` と `spin`） | 版は `spinel 2026.10.25+7675`（コミット [ff8ee97e2](https://github.com/matz/spinel/commit/ff8ee97e214f33fc1f5b9d6226f18e6c15aa6893)。#12504 の取り込み）以降。CI は `2026.10.25+7754`（コミット [b535b42d1](https://github.com/matz/spinel/commit/b535b42d139a6dc9edfe9b9c10e08fb2149fe481)）で確認しています（`.github/workflows/ci.yml` の `SPINEL_COMMIT`）。それより前の Spinel は確認していません |
| Spinel の PIC 版ランタイム | Spinel のソースで `make runtime-pic` を実行して作ります。Spinel を更新したら `make && make runtime-pic` をやり直してください（ランタイムのヘッダより古い `spinel` やランタイムがあると、spinbind が警告を出します） |
| C コンパイラ（`cc`）、`objcopy` / `ar`（binutils） | ネイティブライブラリのビルドに使います |

ネイティブライブラリは、アプリを動かす OS ごとに作ります。どこでビルドできるかは次のとおりです（`[spinbind] platforms` に書いた名前）。

| アプリを動かす OS | `platforms` | ビルドする場所 |
|---|---|---|
| Linux | `"linux"` | Linux |
| macOS | `"macos"` | macOS |
| Windows | `"windows"` | Linux（WSL を含む）からクロスビルド |
| iOS（アルファ版） | `"ios"` | macOS（Apple Silicon）からクロスビルド |
| Android（アルファ版） | `"android"` | Linux か macOS からクロスビルド |

そのホストでビルドできないものは、警告を出して飛ばします。同じ `spin.toml` を Linux と macOS の両方で使えます。

### Linux のアプリで使う場合

[共通](#共通)のものだけで、Linux の上でビルドできます（`platforms = ["linux"]`。既定値）。x64 と arm64 に対応しています。

### macOS のアプリで使う場合

macOS の上でビルドします（`platforms` に `"macos"`）。Linux からのクロスビルドはしません。

- macOS と Xcode のコマンドラインツール（`cc`、`ld`、`ar`）、`make`
- Spinel のソース（git リポジトリ）。Spinel も macOS の上でビルドしておきます
- spinbind は、macOS 用のランタイムを Spinel のソースからビルドし直してキャッシュします（初回のみ）。静的ライブラリからランタイムのシンボルを隠せるよう、`-fno-common` を付けるためです
- Swift のパッケージに xcframework を入れるには、Xcode（`xcodebuild`）が必要です

確認は GitHub Actions の macos-latest（Apple Silicon）だけで行っていて、Intel Mac では確かめていません。

### Windows のアプリで使う場合

Windows 用の DLL は、Linux（WSL を含む）の上で mingw-w64 を使ってクロスビルドします（`platforms` に `"windows"`）。Windows の上で spinbind を動かすことには対応していません。Windows では、WSL を使うのがかんたんです。

1. WSL で `spin run spinbind` を実行し、`bindings/native/win-x64/<lib>.dll` と各言語のバインディングを生成する
2. Windows 側のアプリ（C# や Rust）から、生成したバインディングを参照してビルドする。C# は DLL をアプリの出力ディレクトリへ自動でコピーし、Rust はビルド時に `target/` へコピーします

WSL（Linux）側に必要なもの:

- mingw-w64（`sudo apt install --no-install-recommends gcc-mingw-w64-x86-64-posix`）、`make`、`flock`（util-linux）
- Spinel のソース（git リポジトリ）。Windows 用の Spinel ランタイムを、初回だけそこから自動でビルドします（1 分程度）
- clang と lld（`sudo apt install clang lld`。おすすめ）。あれば clang でビルドします。Ubuntu の mingw GCC 13 はスレッドローカル変数を emutls（アクセスのたびに関数呼び出し）にするので、スレッドを使うコアの処理が clang（Windows ネイティブの TLS）より 3 倍以上遅くなります（割り当ての多いループで 1 周 約 175 ns と約 50 ns）。スレッドを使わないコアではほぼ同じです。clang を使う場合も、ヘッダやライブラリは mingw-w64 のものを使うので、mingw-w64 のパッケージは必要です

Windows 側に必要なものは、使う言語のもの（C# なら .NET 10 SDK、Rust なら rustup の Rust）だけです。DLL が依存するのは Windows 標準の DLL（UCRT を含む）だけなので、ほかのランタイムは要りません。

### iOS・Android のアプリで使う場合（アルファ版）

| | ビルドする場所 | 必要なもの |
|---|---|---|
| iOS（`"ios"`） | Apple Silicon の Mac | Xcode（iOS と iOS シミュレーターの SDK）、`make`、Spinel のソース（git リポジトリ。iOS 用のランタイムをそこからビルドします） |
| Android（`"android"`） | Linux か macOS | Android NDK r26 以降（r30 で確認。`ANDROID_NDK_HOME` か `ANDROID_NDK_ROOT` で場所を指定）、`make`、Spinel のソース（git リポジトリ。Android 用のランタイムをそこからビルドします） |

対象の言語は、iOS が Swift と C、Android が Kotlin と C です。制約は「[モバイル向け（アルファ版）](#モバイル向けアルファ版)」を見てください。

### Rust / C# / Swift / Ruby / Kotlin / C で使う場合

| 言語 | 必要なもの |
|---|---|
| Rust | Rust（cargo） |
| C# | .NET 10 SDK |
| Swift | Swift 5.9 以降（6.4.3 で確認。Linux なら [swiftly](https://www.swift.org/install/linux/) で入れられます） |
| Ruby | CRuby 3.1 以降と ffi gem 1.15 以降（確認は最新の安定版の Ruby（4.0）と ffi 1.17 だけ）。C コンパイラも Spinel も要りません |
| Kotlin（アルファ版） | 生成（Linux・macOS 向けのライブラリに入れる JNI のグルーのビルド）に JDK（`jni.h`。`JAVA_HOME` か PATH の `javac` から探す。21 で確認）。使う側は Kotlin 2.x と Java 9 以降（`java.lang.ref.Cleaner` を使う。2.4.21 で確認）。Android 向けだけなら JDK は要りません |
| C | C コンパイラ。生成したヘッダ `bindings/native/<lib>.h` とライブラリを使います |

`targets` に書いた言語のバインディングだけを生成します。生成するだけなら、その言語の処理系は要りません（Kotlin の JDK を除く）。

## spinbind の使い方

### セットアップ

#### 1. コアに spinbind を依存として追加する

```toml
# core/spin.toml
[dependencies]
spinbind = { git = "https://github.com/waka/spinbind" }   # または { path = "../spinbind" }
```

版を固定するときは、タグを `ref` で指定します（例: `{ git = "https://github.com/waka/spinbind", ref = "v0.1.0" }`）。

#### 2. `bin/spinbind.rb` を置く

```ruby
# core/bin/spinbind.rb
require "spinbind"
Spinbind.run(ARGV)
```

spin には依存パッケージの実行ファイルを直接動かす仕組みがありません。そのため、コア側の `bin/` から呼び出す形にしています。

#### 3. `[spinbind]` セクションを書く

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

#### 4. 公開するメソッドに inline RBS を書く

```ruby
# core/hoge_core.rb
module Hoge
  #: (Integer, Integer) -> Integer
  def self.add(a, b) = a + b

  #: (String) -> String
  def self.greet(name) = "Hello, " + name + "!"
end
```

#### 5. 生成する

```sh
cd core
spin run spinbind
```

あとは、生成された `bindings/` をアプリから参照します（「[各言語から使う](#各言語から使う)」）。

### 使用例

`examples/` に、動く全体の例があります。`examples/core` がコアで、`examples/app/<言語>/` がそれを使うアプリです（C / Rust / C# / Swift / Ruby / Kotlin）。各アプリは同じことをするので、言語ごとの書き方を見比べられます。期待する出力は各アプリの `expected.txt` です。

| コア | 使っている機能 |
|---|---|
| `hoge_core.rb`、`hoge_core/text.rb`（`Hoge` モジュール） | モジュール関数、Integer / Float / bool / String / nil 許容、配列、Hash、例外、複数スレッドからの呼び出し |
| `hoge_core/todo.rb`（`TodoList` と `TodoItem`） | クラスと `new`、オブジェクトの受け渡しとその配列、ブロック（`each_pending`）、保存して後で呼ぶ Proc（`on_change`。`add` と `complete` のたびに呼ばれる）、組み込みの例外クラス（`KeyError`） |

```kotlin
// examples/app/kotlin/Main.kt から
TodoList("home").use { list ->
    list.onChange { event, item -> println("change: $event ${item.title()}") }
    val milk = list.add("milk")
    list.complete(milk.id())
    val n = list.eachPending { item -> println("pending: #${item.id()} ${item.title()}") }
}
```

以下の節の例は、機能ごとの細かい形を示すために、結合テスト用のコア（`test/e2e/*_core`）のものも使っています。

### コマンド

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

#### 環境変数

| 変数 | 意味 |
|---|---|
| `SPINEL_PATH` | `spinel` の実行ファイル、またはそれを含むディレクトリ（`bin/` を含むチェックアウトでも可）。未指定なら `PATH` から探す。`spin` は `spinel` と同じディレクトリから探す |
| `SPINEL_HDR_DIR` | Spinel ランタイムの `lib` ディレクトリ。未指定なら `spinel` の位置からたどる |
| `CC` | Linux 向けの C コンパイラ（既定: `cc`）。`make` と同じく、`ccache cc` のように引数を含めて書けます（空白を含むパスは使えません） |
| `SPINBIND_MINGW_CC` | Windows 向けの C コンパイラ。既定では、`clang` と `ld.lld` があれば clang（`--target=x86_64-w64-mingw32`）、無ければ `x86_64-w64-mingw32-gcc-posix`。`CC` と同じく引数を含めて書けます |
| `SPINEL_WINDOWS_RUNTIME_DIR` | Windows 用にクロスビルドした Spinel のディレクトリ。未指定なら自動でビルドしてキャッシュする（「[アーキテクチャ](#ランタイムのクロスビルド)」） |
| `JAVA_HOME` | JDK のディレクトリ（`targets` に `"kotlin"` があるとき、Linux・macOS 向けの JNI のグルーのビルドで `include/jni.h` を使う。未指定なら PATH の `javac` から探す） |
| `ANDROID_NDK_HOME` / `ANDROID_NDK_ROOT` | Android NDK のディレクトリ（`platforms` に `"android"` があるときに使う。`ANDROID_NDK_HOME` を先に見る） |
| `XDG_CACHE_HOME` | キャッシュの場所（既定: `~/.cache`）。spinbind がビルドした Windows 用・macOS 用・iOS 用・Android 用の Spinel ランタイムを `spinbind/spinel-windows/`・`spinbind/spinel-macos/`・`spinbind/spinel-ios/`・`spinbind/spinel-android/` に置く |
| `SPINBIND_VERBOSE` | 空でなければ、実行する外部コマンドを表示する |

### `[spinbind]` の設定

| キー | 既定値 | 意味 |
|---|---|---|
| `entries` | `[]` | 公開するモジュール関数。`"Module.method"` の形で並べる（`spin ext` の `[ext] entries` と同じ書式）。対象は `def self.xxx` だけ |
| `classes` | `[]` | インスタンスを受け渡すクラス。`new` と public インスタンスメソッドが公開される（「[クラスとオブジェクト](#クラスとオブジェクト)」）。`entries` と `classes` のどちらかは必須 |
| `entry` | `"<package name>.rb"` | spinel に渡す入口ファイル。公開するメソッドがすべて `require` で届く必要がある |
| `out` | `"bindings"` | 出力先ディレクトリ（`spin.toml` からの相対パス） |
| `targets` | `["rust", "csharp"]` | 生成するバインディング（`"rust"` / `"csharp"` / `"swift"` / `"ruby"` / `"kotlin"`）。`kotlin` はアルファ版 |
| `platforms` | `["linux"]` | ネイティブライブラリを作るプラットフォーム（`"linux"` / `"windows"` / `"macos"` / `"ios"` / `"android"`）。どこでビルドできるかは「[必要なもの](#共通)」の表のとおり（`ios` と `android` はアルファ版）。そのホストでビルドできないものは、警告を出して飛ばす |
| `concurrent` | `false` | ホストからの呼び出しを並行に実行する（`true` か、Thread の数の上限）。「[呼び出しを並行に実行する](#呼び出しを並行に実行するconcurrent)」 |
| `lib` | package name | ネイティブライブラリ名（`lib<lib>.so`、`<lib>.dll`）と、C の関数名の接頭辞（`spb_<lib>_`） |

| キー | 既定値 | 意味 |
|---|---|---|
| `[spinbind.rust] crate` | package name | 生成する Rust のクレート名。`core` / `std` / `alloc` / `proc_macro` / `test` は使えない |
| `[spinbind.csharp] namespace` | package name の PascalCase | 生成する C# の名前空間 |
| `[spinbind.swift] module` | package name の PascalCase | 生成する Swift のモジュール名（パッケージ名と、`bindings/swift/<module>/` のディレクトリ名にもなる）。C のヘッダは `C<module>` というモジュールで読み込む |
| `[spinbind.ruby] module` | package name の PascalCase | 公開するモジュールとクラスを入れる Ruby の名前空間（`HogeCore::Hoge.add`） |
| `[spinbind.ruby] gem` | package name | 生成する gem の名前（`require` する名前。`bindings/ruby/<gem>.gemspec` と `lib/<gem>.rb`） |
| `[spinbind.kotlin] package` | package name の英数字を小文字にしたもの（`hoge_core` → `hogecore`） | 生成する Kotlin のパッケージ（`com.example.hogecore` のように `.` でつなげる。小文字の英数字と `_` だけ） |

spin 自体は `[spinbind]` セクションを読まずに無視するので、`spin build` や `spin test` には影響しません。

`[package]` の `name` には英数字と `_` `-`、`version` には英数字と `.` `+` `-` だけが使えます（生成するコードに埋め込むため）。

### 型の対応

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
| `classes` のクラス（例: `TodoList`） | `&TodoList` | `TodoList` | `TodoList` | `TodoList` |
| `Array[TodoList]`（`classes` のクラスの配列） | `&[I]`（`I: Borrow<TodoList>`） | `Vec<TodoList>` | `IReadOnlyList<TodoList>` | `TodoList[]` |
| `Hash[String, TodoList]`（`classes` のクラスを値にする Hash） | `impl IntoIterator<Item = (K, V)>`（`K: AsRef<str>`、`V: Borrow<TodoList>`） | `HashMap<String, TodoList>` | `IEnumerable<KeyValuePair<string, TodoList>>` | `Dictionary<string, TodoList>` |
| `Hash[Integer, TodoList]` | `impl IntoIterator<Item = (K, V)>`（`K: Borrow<i64>`、`V: Borrow<TodoList>`） | `HashMap<i64, TodoList>` | `IEnumerable<KeyValuePair<long, TodoList>>` | `Dictionary<long, TodoList>` |
| `T?`（`bool` 以外） | `Option<T>`（※） | `Option<T>` | `T?` | `T?` |

Ruby では、元の Ruby と同じ型をそのまま受け渡します（`Integer`、`Float`、`true` / `false`、`String`、`Array`、`Hash`、`classes` のクラスのオブジェクト、`nil`）。

Swift では、`Integer` は `Int`、`Float` は `Double`、`bool` は `Bool`、`String` は `String`、配列は `[T]`、Hash は `[K: V]`、`classes` のクラスはクラス、`T?` は Optional です（引数も戻り値も同じ型）。`Int` は 64 ビットの環境だけを対象にしています。

Kotlin では、`Integer` は `Long`、`Float` は `Double`、`bool` は `Boolean`、配列は `List`、Hash は `Map`、nil 許容は `T?` です。

※ Rust で nil 許容の `Array[String]` と Hash の引数は、`Option<&dyn StrList>` や `Option<&dyn StrIntMap>` などになります。`None` は型注釈なしで渡せ、`Some(&...)` には `Vec`、配列、スライス、`HashMap`、`BTreeMap` などをそのまま渡せます。nil 許容の `Hash[String, TodoList]` の引数は `Option<&[(&str, &TodoList)]>`、`Hash[Integer, TodoList]` の引数は `Option<&[(i64, &TodoList)]>`、`Array[TodoList]?` の引数は `Option<&[&TodoList]>` です（`Some(&[("a", &list)])` のように渡します）。

- `classes` のクラス以外の値は、すべて境界でコピーされます。
- String は UTF-8 として受け渡します。Ruby から UTF-8 として不正なバイト列が返った場合は、`EncodingError` になります。
- Hash のキーは C 文字列として渡るので、NUL 文字を含むキーは扱えません。
- `Hash[Integer, TodoList]` を返すとき、キーに 64 ビットに入らない整数があると `TypeError` になります。
- 上の表にない型はエラーになります。対応していないのは、Symbol、ネストした配列、`Hash[String, Float]` などです。ブロックは「[ブロック](#ブロック)」を見てください。
- オブジェクトの配列の要素に nil は入れられません（引数なら NULL のハンドル、戻り値なら nil の要素はエラー）。
- 引数名は `spb` で始められません（生成するコードが内部で使います）。
- 生成する名前がぶつかる場合は、生成する前にまとめてエラーになります。たとえば次のような場合です。
  - C の関数名が同じになる（`Foo.bar_baz` と `FooBar.baz`）
  - 変換後のメソッド名が同じになる（`empty?` と `is_empty` は、どちらも Rust では `is_empty`、C# では `IsEmpty`）
  - 生成物が使う名前と同じになる（C# の `Native`、Rust の `Error` や `fmt`、クラスの `dispose` や `same_object` など）
  - C# でメソッド名が型名と同じになる（`Hoge.hoge`）
- Rust で `r#` を付けても使えない名前（`crate` / `self` / `super` / `Self`）は、末尾に `_` を付けます（`crate` は `crate_()`）。

#### エラーになる例

spinbind は、公開できないメソッドをまとめて報告します。

```
spinbind: some methods cannot be exported:
  E.noann: missing inline RBS annotation (spinel infers `#: (untyped, untyped) -> untyped`; write it right before the def, adding `?` if it can return nil)
  argument s of E.badtype (core.rb:5): type `Symbol` cannot be exported (supported: ...)
  E.two (core.rb:13): RBS has 2 arguments, but the method has 1
  return value of Kinds.bumped (kinds.rb:60): RBS says `Integer`, but spinel compiled it as `sp_oint`
```

最後の例は、Spinel の推論で nil になりうると判断された値です（モジュールのインスタンス変数など）。注釈を `Integer?` に変えるか、nil にならない書き方にしてください。

### クラスとオブジェクト

`[spinbind] classes` に書いたクラスは、インスタンスをホスト（アプリ）との間で受け渡せます。ホストは Ruby オブジェクトへの参照を持ち、メソッドを呼べます。

```toml
[spinbind]
entries = ["Shop.total"]
classes = ["TodoList", "Item"]
```

```ruby
class TodoList
  #: (Integer) -> void
  def initialize(cap) = (@items = []; @cap = cap)

  #: (String) -> Integer
  def add(title)
    raise ArgumentError, "list is full" if @items.size >= @cap
    @items << title
    @items.size
  end

  #: () -> Array[String]
  def items = @items.dup

  private

  def secret = 42        # private は公開されない
end

module Shop
  #: (Item, Item?) -> Integer
  def self.total(a, b) = b.nil? ? a.price : a.price + b.price
end
```

- **公開されるもの**: `new` と、public なインスタンスメソッドとクラスメソッド（`def self.xxx`）がすべて公開されます。親クラスから継承したメソッドも、子クラスのメソッドとして公開されます（注釈は定義したクラスのものを使い、親クラスは `classes` に無くても構いません）。`initialize` を継承している場合、`new` は親クラスの `initialize` の引数を取ります。`initialize` と公開するメソッドには、inline RBS が必須です（`initialize` の戻り値は `void` と書きます）。公開したくないメソッドは `private` にしてください。
- **ほかの型での利用**: `classes` のクラスは、モジュール関数やほかのメソッドの引数・戻り値にも使えます（nil 許容の `TodoList?` も使えます）。
- **参照の意味**: Ruby と同じく参照の受け渡しです。同じオブジェクトを指す参照はどれも、状態の変化を共有します。同じ Ruby オブジェクトが返ってきた場合は、同じハンドルになります。
- **寿命**: ホストが参照を持っている間は、Ruby 側の GC から守られます。最後の参照を手放すと、GC の対象になります。

#### Rust

```rust
use objs::{shop, Item, TodoList};

let list = TodoList::new(3)?;            // TodoList.new
list.add("milk")?;                        // &self で呼べる
let items: Vec<String> = list.items()?;
let alias = list.clone();                 // 同じ Ruby オブジェクトへの参照を増やす
assert!(alias.same_object(&list));
let apple = Item::new("apple", 120)?;
shop::total(&apple, None)?;
```

- クラスはクレート直下の構造体になります（`objs::TodoList`）。
- `Drop` で参照を手放し、`Clone` で参照を増やします（中身は複製しません）。同一性は `same_object` で比べます。
- `Send + Sync` なので、`Arc` で共有して複数のスレッドから呼べます。

#### C#

```csharp
using ObjsCore;

using var list = new TodoList(3);         // TodoList.new
list.Add("milk");
string[] items = list.Items();
using var apple = new Item("apple", 120);
Shop.Total(apple, null);
```

- クラスは `IDisposable` な `public sealed class` になります。`Dispose` で参照を手放します。
- `Dispose` を忘れても、ファイナライザが参照を手放します（`SafeHandle` を使っています）。
- `Dispose` 済みの参照を使うと `ObjectDisposedException` になります。同一性は `SameObject` で比べます。

Swift・Ruby・Kotlin でのクラスの扱いは、「[各言語から使う](#各言語から使う)」の各言語の節にあります。

#### クラスメソッド

クラスの `def self.xxx` は、Rust では関連関数（`TodoList::make(...)`）、C# では静的メソッド（`TodoList.Make(...)`）になります。C の関数名は `spb_<lib>_<class>_s_<method>` です。子クラスには、継承したクラスメソッドも生成します。子クラスから呼ぶと Ruby 側も子クラスから呼ぶので、`def self.create(n) = new(n)` を `Dog` から呼べば `Dog` のインスタンスができます（戻り値の型は注釈どおりで、C# では実際のクラスのオブジェクトとして返ります）。クラスメソッドは `entries` には書けません（`classes` のクラスのものが自動で公開されます）。

#### 継承

`classes` に親クラスと子クラスを並べると、ホスト側でも親子関係が使えます。オーバーライドしたメソッドは、親の型のまま呼んでも Ruby 側で子の実装に振り分けられます。

```ruby
class Animal
  #: (String) -> void
  def initialize(name) = (@name = name)
  #: () -> String
  def speak = "..."
end

class Dog < Animal
  #: () -> String
  def speak = "Woof"
  #: () -> String
  def fetch = "fetch!"
end
```

```rust
let dog = Dog::new("rex")?;           // Animal の initialize の引数を取る
dog.speak()?;                          // Deref で Animal のメソッドが使える（"Woof"）
zoo::hear(&dog)?;                      // &Dog は &Animal の引数に渡せる
let a: Animal = zoo::any(0)?;          // 親の型で返ったもの
if a.is::<Dog>() {
    let d: Dog = a.downcast::<Dog>().unwrap();   // 違えば Err で元の値が戻る
}
let up: Animal = dog.clone().into();   // アップキャスト
```

```csharp
using var dog = new Dog("rex");
Zoo.Hear(dog);                         // Dog は Animal を継承している
using var a = Zoo.Any(0);              // 実際のクラスのオブジェクト（Dog）として返る
if (a is Dog d) d.Fetch();
```

- Rust: 子クラスは `Deref<Target = 親>`、`AsRef` / `Borrow` / `From`（すべての祖先）を実装します。nil 許容の引数（`Option<&Animal>`）には `Some(dog.as_ref())` のように渡します。
- C#: 子クラスは親クラスを継承し、子孫の無いクラスだけが `sealed` です。オブジェクトを返すところ（配列の要素、Hash の値を含む）では、実際のクラスに一番近い公開クラスのオブジェクトを作ります。
- 親クラスで公開しているメソッドは、子クラスには生成しません（継承や `Deref` で親のものを使います）。親クラスを `classes` に入れない場合は、継承したメソッドを子クラスに直接生成します。
- 親クラスの配列（`Array[Animal]`）や Hash（`Hash[String, Animal]`）には、子クラスのインスタンスを混ぜて渡せ、混ざったものを受け取れます（C# では要素も実際のクラスのオブジェクトになります）。

#### 公開できないもの

次のものは、メソッドごとに理由を示してエラーまたは警告になります。

| 対象 | 扱い |
|---|---|
| RBS 注釈の無い public メソッド | エラー（`private` にするか、注釈を書く） |
| Spinel が値型（構造体の値渡し）にしたクラス | エラー（Spinel は不変で小さなクラスを値型にすることがあります） |
| `classes` に無いクラスを使う引数・戻り値 | エラー（`classes` に追加するよう案内する） |
| 注釈にブロックの型が無い、ブロックを取るメソッド | 警告を出して飛ばす（「[ブロック](#ブロック)」） |
| `attr_*` で作ったメソッド、演算子（`==`、`+` など）、セッター（`name=`） | 警告を出して飛ばす（未対応） |
| 省略可能引数・可変長引数のあるメソッド | エラー |
| RBS 注釈の無い public なクラスメソッド（`def self.xxx`） | エラー（`private_class_method` にするか、注釈を書く） |
| 同じクラスの、同じ名前のクラスメソッドとインスタンスメソッド（`self.size` と `size`） | エラー（Rust・C# で同じ名前になる） |

### ブロック

呼び出しの中で使い切るブロック（`each` のように、メソッドから戻る前に呼び終わるもの）は、ホストのクロージャ（Rust）やデリゲート（C#）として渡せます。ブロックの型は、標準の RBS の書き方で注釈に書きます。`yield` でも `&block` の `call` でも構いません。

```ruby
module Blk
  #: (Integer) { (Integer) -> void } -> Integer
  def self.each_n(n)
    n.times { |i| yield i }
    n
  end
end

class Bag
  #: (Integer) { (String, Integer) -> bool } -> Integer
  def count_if(base)
    n = 0
    @items.each_with_index { |x, i| n += 1 if yield(x.name, base + i) }
    n
  end

  #: () { (Item) -> void } -> Integer
  def each_item(&block)
    @items.each { |x| block.call(x) }
    @items.length
  end
end
```

```rust
let mut sum = 0;
blk::each_n(4, |i| { sum += i; Ok(()) })?;
let n = bag.count_if(2, |name, k| Ok(name.len() as i64 + k > 6))?;
```

```csharp
long sum = 0;
Blk.EachN(4, i => { sum += i; });
long n = bag.CountIf(2, (name, k) => name.Length + k > 6);
```

- **型**: ブロックの引数は `Integer` / `Float` / `bool` / `String` / `classes` のクラス、戻り値は `void` / `Integer` / `Float` / `bool` / `String` です。nil 許容の型は使えません。ブロックは省略できません（`?{ ... }` は書けません）。
- **Rust**: ブロックの引数はクレートの関数の最後の引数で、型は `FnMut(<引数>) -> Result<<戻り値>>` です。`Send` も `'static` も要らないので、外の変数を `&mut` で借りたり、`Rc` を閉じ込めたりできます。文字列は `&str`、オブジェクトは `&Item`（呼び出しの間だけ借りたもの。`clone` すれば外に持ち出せます）として渡ります。
- **C#**: ブロックの引数はメソッドの最後の引数で、型は `Action<...>` か `Func<..., R>` です。オブジェクトは参照を 1 つ持った `Item` として渡るので、そのまま外に持ち出せます（使い終わったら `Dispose` してください）。
- **例外**: クロージャが `Err` を返すか、デリゲートが例外を投げると、ブロックを呼んだところで Ruby の例外になります。Ruby 側で rescue されなければ、呼び出し全体が失敗します。
  - Rust: `Err` の `class` と `message` が、そのまま Ruby の例外のクラス名とメッセージになり、呼び出しの `Err` として戻ります。クロージャの中では、コアの呼び出しの `Err` を `?` でそのまま返せます。
  - C#: 呼び出しが失敗すると、デリゲートが投げた元の例外が投げ直されます（`ArgumentException` なら `ArgumentException`）。Ruby の例外のクラス名は、`SpinelException` ならその `ClassName`、それ以外は `RuntimeError` です。
  - Rust のクロージャの中の panic は、C の境界の手前で止め、呼び出しから戻った後に再開します。
- **再入**: ブロックの中から、同じコアの関数を呼べます（さらにブロックを渡しても構いません）。
- **スレッド**: ブロックは、呼び出したスレッドで実行されます。スレッドを使うコアでも同じです。ディスパッチスレッドは、ブロックの実行を呼び出したスレッドに依頼し、終わるのを GC の外で待ちます。
  - ブロックの中で別のスレッドを起こしてコアを呼ばせ、それが終わるのを待つと、デッドロックします（外側の呼び出しが終わっていないため）。
- **ブロックを保存しない**: コアがブロックを Proc としてインスタンス変数などに保存し、メソッドから戻った後に呼ぶことはできません（ホストのクロージャは、呼び出しが終わると無くなります）。保存して後で呼ぶものは、次の「[保存して後で呼ぶ Proc](#保存して後で呼ぶ-proc)」の書き方にします。

### 保存して後で呼ぶ Proc

コアがインスタンス変数などに保存し、メソッドから戻った後に呼ぶもの（イベントハンドラなど）は、ブロックではなく Proc 型の引数（`^(引数) -> 戻り値`）として注釈に書きます。ホストからは、クロージャ（Rust）やデリゲート（C#）として渡せます。

```ruby
class Button
  #: (String, ^(String, Integer) -> void) -> void
  def initialize(label, on_click)
    @label = label
    @on_click = on_click
    @clicks = 0
  end

  #: () -> Integer
  def click
    @clicks += 1
    @on_click.call(@label, @clicks)
    @clicks
  end
end

module Bus
  @handlers = []

  #: (^(Integer) -> void) -> Integer
  def self.on(handler)
    @handlers << handler
    @handlers.length
  end

  #: (Integer) -> Integer
  def self.emit(x)
    @handlers.each { |h| h.call(x) }
    @handlers.length
  end
end
```

```rust
let total = Arc::new(AtomicI64::new(0));
let t = total.clone();
bus::on(move |x| { t.fetch_add(x, Ordering::SeqCst); Ok(()) })?;
bus::emit(3)?;
let btn = Button::new("ok", |label, n| { println!("{} clicked {}", label, n); Ok(()) })?;
```

```csharp
long total = 0;
Bus.On(x => Interlocked.Add(ref total, x));
Bus.Emit(3);
var btn = new Button("ok", (label, n) => Console.WriteLine($"{label} clicked {n}"));
```

- **型**: Proc の引数と戻り値に使える型は、ブロックと同じです。Proc 型の引数は、モジュール関数・クラスメソッド・インスタンスメソッド・`new`（`initialize`）のどこにでも、いくつでも書けます。ブロックを取る Proc（`^(T) { ... } -> U`）は使えません。
- **nil 許容**: `(^(T) -> U)?` と書くと、ホストから nil を渡せます。Rust では `Option<Box<dyn Fn(...) -> Result<...> + Send + Sync>>`（`None` に型注釈は要りません。渡すときは `Some(Box::new(|x| ...))`）、C# では `Action<...>?` / `Func<...>?` です。
- **Rust**: 型は `Fn(<引数>) -> Result<<戻り値>> + Send + Sync + 'static` です。後でどのスレッドから呼ばれるか分からず、同時に呼ばれることもあるためです。状態を変えるなら、`Mutex` や `Atomic*` を使ってください。クロージャの中の panic は、Ruby の `RuntimeError` になります（呼び出しの後で再開する場所が無いため）。
- **C#**: 型は `Action<...>` か `Func<..., R>` です。デリゲートが投げた例外は、Ruby の例外になります（クラス名は、`SpinelException` ならその `ClassName`、それ以外は `RuntimeError` で、メッセージは「型名: メッセージ」）。
- **例外**: Proc を呼んだところで Ruby の例外になります。Ruby 側で rescue されなければ、そのとき実行中の呼び出し（`emit` など）が失敗します。
- **再入**: Proc の中から、同じコアの関数を呼べます。
- **スレッド**: ホストの呼び出しの中で呼ばれた Proc は、ブロックと同じく、呼び出したスレッドで実行されます。スレッドを使うコアの `Thread` から呼ばれた Proc は、その Thread（ホストのどのスレッドでもない OS スレッド）で実行されます。その間は GC を止めません。
  - Proc の中からコアを呼ぶと、ふつうの呼び出しとして実行されます。ただし、その Thread の終わりを待っているホストの呼び出しがあると、デッドロックします（外側の呼び出しが終わっていないため）。
- **寿命**: コアが Proc を手放して GC で回収されると、ホストのクロージャは drop され（Rust）、デリゲートへの参照は外れます（C#）。回収のタイミングは Spinel の GC 次第です。プロセスの終了時にまだ保存されているものは、解放しません（ホストはもう終了の処理に入っているため）。

#### Proc を返すメソッド

戻り値の型を Proc 型にすると（`#: (Integer) -> ^(Integer) -> Integer`）、コアが作った Proc をホストから呼べます。

```ruby
module Maker
  #: (Integer) -> ^(Integer) -> Integer
  def self.adder(n) = ->(x) { x + n }
end
```

```rust
let add5 = maker::adder(5)?;        // crate::MakerAdderProc
println!("{}", add5.call(10)?);     // 15。drop で手放す
```

```csharp
using var add5 = Maker.Adder(5);    // MakerAdderProc
Console.WriteLine(add5.Invoke(10)); // 15。Dispose で手放す
```

- **型**: 返した Proc は、`<モジュールかクラス><メソッド名>Proc`（クラスメソッドなら `<クラス>S<メソッド名>Proc`）という型で包まれます。Rust では `call`（`&self`。`Send` / `Sync` なので別のスレッドへ送れます）、C# では `Invoke` で呼びます。Proc の引数と戻り値には、ふつうのメソッドの引数と戻り値と同じ型（配列やオブジェクトも）を使えます。`(^(T) -> U)?` なら、nil は Rust で `None`、C# で `null` になります。
- **寿命**: ホストが手放すまで（Rust の drop、C# の Dispose か GC のファイナライザ）、コアの GC は Proc を回収しません。Proc が閉じ込めた値（インスタンスメソッドが返したなら `self`）も残ります。C# で Dispose した後に `Invoke` を呼ぶと `ObjectDisposedException` です。
- **ホストが渡した Proc**: ホストが Proc 型の引数で渡したクロージャをコアがそのまま返すと、呼んだときにホストのクロージャが動きます。

### スレッドを使うコア

コアが `Thread`、`Mutex`、`Queue` などを使うと、spinel はスレッド対応のランタイムでビルドします（`--print-build` に `-DSP_THREADS` が出ます）。spinbind はこれを自動で検出し、shim を次の方式に切り替えます。設定は要りません。

- shim は専用のスレッド（ディスパッチスレッド）を 1 本立て、初期化もすべての呼び出しもそこで実行します。ホストのスレッドは依頼を渡して終わるのを待つだけなので、どのスレッドから呼んでも構いません。
- 依頼を待っている間、ディスパッチスレッドは Spinel の GC から見て「外にいる」状態になります。コアの Thread が GC を起こしても、ホストの処理を待たずに進みます。
- コアの Thread は、呼び出しから戻った後も動き続けます。トップレベルで常駐スレッドを始めても構いません。
- 呼び出しは今までどおり 1 本ずつ実行されます。時間のかかる処理は、コアの中で Thread を起こしてすぐ返す形にするか、下の `concurrent` を使ってください（呼び出しの中で長く待つと、その間ほかの呼び出しが止まります）。
- コアの Thread とホストからの呼び出しは、同じオブジェクトに同時にアクセスしえます。排他は Ruby の `Mutex` で行ってください。
- 1 回の呼び出しには、スレッドを使わないコアよりもスレッドの受け渡しの分（1 µs 未満）が余分にかかります（手元の計測では 1 回あたり 0.7 µs 程度）。

ビルドには Spinel の `make runtime-pic` で作られる `lib/libspinel_rt_mt_pic.a` が必要です。Windows 用 DLL も作れます（Windows 用のランタイムは、スレッド版も含めて自動でビルドされます）。ライブラリの読み込み・fork・プロセスの終了についての注意は、「[スレッドを使うコアの注意](#スレッドを使うコアの注意)」にあります。

#### 呼び出しを並行に実行する（`concurrent`）

```toml
[spinbind]
concurrent = true   # または Thread の数の上限（2〜1024。true は 64）
```

ふつうは、ホストからの呼び出しは 1 本ずつに並びます。コアの中で I/O を待つ（HTTP、DB、`sleep` など）と、その間はほかのスレッドからの呼び出しも待たされます。`concurrent` を書くと、呼び出しをコアの中の Spinel の Thread の組（pool）で実行するので、別々のスレッドからの呼び出しが並行に進みます。Spinel の Thread は GVL なしで動くので、計算も複数の CPU で同時に進みます。

- 向いている使い方: Puma など複数のスレッドでリクエストを処理するサーバー、GUI のアプリ（裏で時間のかかる同期をしながら、UI のスレッドからコアを読む）、1 つの処理を複数のスレッドに分けてコアに投げるもの。
- **コアは並行に呼ばれることを前提に書いてください。** 呼び出しどうしが同時に走るので、モジュールやオブジェクトの状態を書き換えるところは `Mutex` で守る必要があります（Spinel では、守らずに Array や Hash を同時に書き換えるとプロセスが落ちることがあります）。`concurrent` を書かなければ、今までどおり 1 本ずつです。
- コアは自動でスレッドを使うコアになります（上の制約も同じです。コア自身が Thread を使う必要はありません）。
- pool の Thread は 2 本から始まり、同時の呼び出しが増えると上限まで増えます。依頼が来なくなった Thread は 50 ms ほどで終わり、2 本に戻ります。上限を超えた呼び出しは、空くまで待ちます。
- ブロックは、今までどおり呼び出したスレッドで動きます。ブロックの中からコアを呼んでも構いません（ほかの Thread が実行します）。保存して後で呼ぶ Proc も、呼び出しの中で呼ばれたものは呼び出したスレッドで、コアの Thread から呼ばれたものはその場で動きます。
- 1 本のスレッドから続けて呼ぶときの 1 回の時間は、1 本ずつのときと同じくらいです（手元の計測で 1 µs 前後）。同時の呼び出しが増えた直後は、増えた Thread が減るまで少し遅くなります（数 µs）。

### async で呼ぶ

Swift と C# には、ブロックを取らない関数・メソッドごとに async 版も生成します。中では、裏のスレッドで同期版を呼んで待ちます。GUI のアプリで、時間のかかる呼び出しで UI のスレッドを止めないために使います。

```swift
// Swift: 同じ名前の async throws 版（macOS 10.15 / iOS 13 以降）
let n = try await Hoge.add(a: 40, b: 2)
async let a = Conc.work(ms: 300)       // 同時に待つ
async let b = Conc.work(ms: 300)
let (x, y) = try await (a, b)
```

```csharp
// C#: Task を返す XxxAsync
long n = await Hoge.AddAsync(40, 2);
long[] ws = await Task.WhenAll(Conc.WorkAsync(300), Conc.WorkAsync(300));
```

- 呼び出しが並行に進むのは、[`concurrent`](#呼び出しを並行に実行するconcurrent) のコアだけです。そうでないコアでは、async 版でも呼び出しは 1 本ずつに並びます（UI のスレッドを止めない役には立ちます）。
- ブロックを取るメソッドとコンストラクタ（`new`）には、async 版はありません。ブロックは呼び出したスレッドで動く約束なので、裏のスレッドで動かす async 版とは合わないためです。必要なら、裏のスレッドから同期版を呼んでください。
- Swift: async 版は同期版と同じ名前なので、async の文脈（async 関数の中、SwiftUI の `.task` など）では async 版が選ばれ、`try await` が必要になります（付けないとコンパイルエラー）。async の文脈から同期のまま呼びたいときは、同期の関数の中から呼んでください。
- C#: async 版の名前（`AddAsync` など）が、コアの別のメソッドの名前（`add_async` など）とぶつかるときは、その async 版は作らずに警告を出します。中は `Task.Run`（スレッドプール）です。
- Rust には async 版を生成しません。tokio などでは `tokio::task::spawn_blocking(|| hoge_core::hoge::add(40, 2))` で包んでください（特定の async ランタイムに依存させないため）。
- Ruby には async 版はありません。呼び出しの間は GVL を外すので、`Thread.new { ... }` で包めば並行に待てます。
- Kotlin には async 版はありません（コルーチンから呼ぶときは `withContext(Dispatchers.IO)` などで包んでください）。

### 生成されるもの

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
    osx-arm64/
      lib<lib>.dylib          共有ライブラリ（install_name は @rpath/lib<lib>.dylib）
      lib<lib>.a              静的ライブラリ（Rust / Swift 用。ランタイム込み）
      <lib>.libs
    ios-arm64/                iOS の実機用（iossimulator-arm64/ はシミュレーター用）
      lib<lib>.a              静的ライブラリ（ランタイム込み。xcframework に入る）
      <lib>.libs
    android-arm64/            Android の arm64-v8a 用（android-x64/ は x86_64 用。主にエミュレーター）
      lib<lib>.so             共有ライブラリ（ランタイム込み。アプリの jniLibs/<ABI>/ に置く）
  rust/
    Cargo.toml  build.rs  src/lib.rs
  csharp/
    <namespace>.csproj  Native.g.cs  <Module>.g.cs  <Class>.g.cs
  swift/<module>/
    Package.swift
    Sources/C<module>/        module.modulemap と <lib>.h（C のヘッダを Swift に読み込む。Linux 用）
    C<module>.xcframework/    macOS・iOS・iOS シミュレーター用の静的ライブラリ・ヘッダ・module map（macOS の上で生成したときだけ）
    C<module>.libs            xcframework の静的ライブラリが必要とするシステムライブラリ
    Sources/<module>/         Runtime.swift  <Module>.swift  <Class>.swift  Procs.swift
  ruby/
    <gem>.gemspec
    lib/<gem>.rb              require するファイル
    lib/<gem>/                runtime.rb（ネイティブライブラリの読み込みと ffi の宣言）  <module>.rb  <class>.rb  procs.rb
  kotlin/
    src/<package>/            Runtime.kt  <Module>.kt  <Class>.kt
    jniLibs/<ABI>/            Android 用の lib<lib>.so（arm64-v8a / x86_64。android をビルドしたときだけ）
```

中間生成物は `core/build/spinbind/` に置かれ、`spin clean` で消えます。中身は、spinel が出力した C、shim の C、Kotlin の JNI のグルーの C、オブジェクトファイル、クラス用に生成したファサード（`spinbind_facade.rb`）です。

### 各言語から使う

#### Rust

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
- Linux と macOS では静的ライブラリをリンクするので、実行時に `.so` / `.dylib` は要りません。ネイティブライブラリの場所は、環境変数 `SPINBIND_<LIB>_NATIVE_DIR`（`<rid>` のディレクトリそのもの）で上書きできます。
- Windows では、どちらのターゲットでも同じ DLL を使います。ビルド時に DLL を `target/<profile>`（と `deps/`、`examples/`）へコピーするので、`cargo run` や `cargo test` でそのまま動きます。配布するときは、exe と同じ場所に `<lib>.dll` を置いてください。

  | ビルドする場所 | ターゲット | 必要なもの |
  |---|---|---|
  | Windows | `x86_64-pc-windows-msvc`（rustup の既定） | 追加なし（DLL を `raw-dylib` で参照する） |
  | Linux / WSL（クロスビルド） | `x86_64-pc-windows-gnu` | mingw-w64（リンカ。同梱の `lib<lib>.dll.a` にリンクする） |
  | Windows | `x86_64-pc-windows-gnu` | MSYS2 などの mingw-w64（リンカの `x86_64-w64-mingw32-gcc`） |

- nil 許容の String 配列や Hash の引数は、`Option<&dyn ...>` で受け取ります。
  ```rust
  // test/e2e/kinds_core の例
  kinds::hsum_opt(None)?;                     // 型注釈は不要
  kinds::hsum_opt(Some(&map))?;               // HashMap / BTreeMap
  kinds::hsum_opt(Some(&[("a", 1), ("b", 2)]))?;
  kinds::count_strs(Some(&vec_of_strings))?;  // Vec<String> / [&str; N] / &[S]
  ```

#### C#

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
- ネイティブライブラリ（`<lib>.dll` / `lib<lib>.so` / `lib<lib>.dylib`）は、実行する OS と CPU のものが、参照しているアプリの出力ディレクトリへ自動でコピーされます。読み込むのは、バインディングのアセンブリと同じディレクトリからだけです（Windows で、`PATH` やカレントディレクトリに置かれた同じ名前の別の DLL を読み込まないため）。
- 名前空間にモジュール名と同じ部分があると（`Hoge.Core` と `Hoge` など）、利用側で `Hoge.Add` が名前空間として解釈されてしまいます。spinbind はこの場合に警告を出します。

#### Swift

```swift
// app/swift/Package.swift
dependencies: [.package(path: "../../bindings/swift/HogeCore")],
targets: [.executableTarget(name: "HogeApp", dependencies: [.product(name: "HogeCore", package: "HogeCore")])]
```

```swift
import HogeCore

let n = try Hoge.add(a: 40, b: 2)
let s = try Hoge.greet(name: "Swift")
let i = try Hoge.findIndex(list: [5, 7, 9], v: 9)   // Int?
let b = try Hoge.isPositive(n: -3)                    // Hoge.positive?
do { _ = try Hoge.check(n: 0) }
catch let e as SpinelError { print("\(e.className): \(e.message)") }
```

- Ruby のモジュールごとに `public enum` ができ、関数は `static func` です。関数名と引数ラベルは camelCase（`find_index` は `findIndex`、`positive?` は `isPositive`、`save!` は `saveBang`）で、引数ラベルは Ruby の引数名です。
- `raise` は `SpinelError`（`className`、`message`）として投げられます。すべての関数は `throws` です。
- クラスは Swift のクラスで、最後の参照が無くなると（`deinit`）Ruby 側で GC の対象になります。`sameObject(_:)` で同じ Ruby オブジェクトかを調べられます。Ruby の継承は Swift のクラスの継承になり、親の型で返ったものも実際のクラスのオブジェクトなので、`as?` / `is` で調べられます。クラスメソッドは `class func` です。
- ブロックはエスケープしないクロージャ（`(Int) throws -> Void` など）です。クロージャが投げたエラーは Ruby の例外になり、呼び出しが失敗したときは元のエラーが投げ直されます。保存して後で呼ぶ Proc は `@escaping @Sendable` のクロージャ、Proc を返すメソッドは関数のように呼べる（`callAsFunction`）クラスを返します。
- オブジェクトと、返した Proc を包むクラスは `Sendable` です（呼び出しはライブラリの中で直列化されます）。
- ネイティブライブラリは静的リンクします。
  - macOS と iOS: spinbind が macOS の上で `bindings/swift/<module>/C<module>.xcframework`（静的ライブラリ・ヘッダ・module map。`platforms` にあるもののうち macOS・iOS の実機・iOS シミュレーターの分）を作り、`Package.swift` はそれを `binaryTarget` として使います。`unsafeFlags` を使わないので、git の URL での依存や、Xcode のプロジェクトへの追加（File > Add Package Dependencies）でも使えます。xcframework を作るには Xcode（`xcodebuild`）が必要です。
  - Linux（と xcframework の無い macOS）: `Package.swift` が `bindings/native/<rid>/lib<lib>.a` を `unsafeFlags` でリンクします。SwiftPM は `unsafeFlags` を使うパッケージを、パスでの依存（`.package(path:)`）からしか使わせないので、git の URL では依存できません。
- git の URL で配るときは、`bindings/swift/<module>/`（xcframework を含む）をリポジトリの直下に置いてください（SwiftPM は `Package.swift` がリポジトリの直下にあることを求めます）。xcframework を zip にしてリリースに置く形（`url:` と `checksum:`）は対応予定です。
- Linux（x64 / arm64）、macOS（arm64 / x64）、iOS（実機とシミュレーター。arm64）で使えます。macOS 向けは `platforms` に `"macos"`、iOS 向けは `"ios"` を足し、macOS の上で生成してください。
- iOS は xcframework が必須です（`Package.swift` は iOS 向けのビルドでも macOS の上で評価されるため、`bindings/native` を直接リンクする方式は使えません）。`platforms` に `"ios"` があると、`Package.swift` の最小の iOS の版は 13.0 になります。使う側のアプリ（や Package.swift の `platforms`）も iOS 13.0 以上にしてください。
- Swift のモジュール名とモジュール・クラスの名前が同じだと（既定の `Kinds` と `Kinds` モジュールなど）、利用側で `Kinds.Xxx` がモジュールを指せなくなります。spinbind はこの場合に警告を出します。

#### Ruby

```ruby
# app/ruby/Gemfile
gem "hoge_core", path: "../../bindings/ruby"
```

```ruby
require "hoge_core"

HogeCore::Hoge.add(40, 2)              # => 42
HogeCore::Hoge.greet("Ruby")           # => "Hello, Ruby!"
HogeCore::Hoge.find_index([5, 7, 9], 4) # => nil
HogeCore::Hoge.positive?(-3)           # => false
begin
  HogeCore::Hoge.check(0)
rescue ArgumentError => e
  e.message                            # => "n must be positive"
end
```

- API は元の Ruby と同じ形です。`[spinbind.ruby] module` の名前空間の下に、同じ名前のモジュールとクラスができ、メソッド名（`valid?` や `save!` も）と引数の並びもそのままです。
- 呼び出しは [ffi gem](https://github.com/ffi/ffi) で `bindings/native/<rid>/` の共有ライブラリ（`lib<lib>.so` / `lib<lib>.dylib` / `<lib>.dll`）を呼びます。C コンパイラも Spinel も要りません。置き場所は環境変数 `SPINBIND_<LIB>_NATIVE_DIR`（rid のディレクトリ）で変えられます。gem にネイティブライブラリは入らないので、今はパスで依存して使います。
- 呼び出しの間は GVL を外します（ffi の `blocking: true`）。ほかの Ruby のスレッドは止まりません。コアへの呼び出しそのものは、ほかの言語と同じく 1 つずつに並びます。コアの中で I/O を待つなら、[`concurrent`](#呼び出しを並行に実行するconcurrent) で並行にしてください（Puma などで複数のスレッドから呼ぶとき）。
- Puma の cluster モードで `preload_app!` を使うときは、親プロセスでスレッドを使うコア（`concurrent` のコアも）を呼ばないでください。fork した子プロセスからは呼べなくなります（「[スレッドを使うコアの注意](#スレッドを使うコアの注意)」）。
- コアの例外は、組み込みの例外クラス（`ArgumentError`、`KeyError`、`Errno::ENOENT` など）ならそのクラスのまま投げます。コアで定義した例外クラスなど、それ以外は `<module>::SpinelError`（`class_name` に元のクラス名）になります。
- 引数の型が違うと `TypeError`、64 ビットに入らない Integer は `RangeError` です。`bool` の引数は Ruby の真偽のとおりに扱います（`nil` は false）。String は UTF-8 にして渡し（UTF-8・US-ASCII・ASCII-8BIT の文字列はそのまま）、返った String は UTF-8 です。UTF-8 として不正なバイト列も、例外にせずにそのまま返します（`valid_encoding?` が false）。
- クラスは Ruby のクラスで、Ruby の継承もそのままです。親の型で返ったものも実際のクラスのオブジェクトです。参照が無くなると（GC で）コア側でも GC の対象になります。同じコアのオブジェクトを指すものどうしは `==` / `eql?` / `hash` が等しくなります（包みは別のオブジェクトなので `equal?` は偽）。`new` を公開しないクラスは `new` が private です。
- ブロックはふつうのブロックです。`break`・`next`・`throw`・例外も Ruby と同じ意味になります。ブロックを書いたメソッドから抜ける `return` だけは使えません（`LocalJumpError`）。保存して後で呼ぶ Proc の引数には、`call` に応えるもの（Proc、lambda、`Method` など）を渡せます。Proc を返すメソッドは、`call`（`[]`、`to_proc` も）で呼べるオブジェクトを返します。
- ブロックと Proc は、C の関数の途中を `break` や例外で飛び越えないよう、別の Fiber の中で実行します。呼び出し元の Fiber ローカルな値（`Thread.current[:x]`）と Fiber の storage（`Fiber[:x]`）は、実行の前に写し、終わったら（例外で終わっても）呼び出し元に写し戻すので、ブロックからは呼び出し元の Fiber の中で動いているのと同じに見えます（写す分、値が多いほどブロック 1 回あたりの時間が少し増えます。値が 3 つと storage で 1 µs → 3 µs ほど）。コアの Thread から呼ばれた Proc は、ffi gem のコールバック用のスレッドで動きます。
- Linux と macOS で確かめています。Windows の DLL も同じ仕組みで読めるはずですが、確かめていません。iOS は対象外です。

#### Kotlin（アルファ版）

```kotlin
import hogecore.Hoge
import hogecore.SpinelException

Hoge.add(40, 2)                         // 42L
Hoge.greet("Kotlin")                    // "Hello, Kotlin!"
Hoge.findIndex(listOf(5, 7, 9), 4)      // null
Hoge.isPositive(-3)                     // false
try {
    Hoge.check(0)
} catch (e: SpinelException) {
    e.className                         // "ArgumentError"
    e.message                           // "n must be positive"
}
```

- Ruby のモジュールは `object`、クラスは `class`、クラスメソッドは `companion object` の関数です（どれも `@JvmStatic` 付き）。メソッド名と引数名は camelCase（`valid?` は `isValid`、`save!` は `saveBang`）。例外は `SpinelException`（`className` と `message`）で、不正な UTF-8 の文字列が返ると `EncodingError` になります。
- 呼び出しは JNI です。spinbind が JNI のグルー（C）を生成して、ネイティブライブラリ（`lib<lib>.so` / `lib<lib>.dylib`）に一緒にリンクします。Kotlin 側は最初の呼び出しで `System.loadLibrary("<lib>")` を呼びます。グルーを入れるのは Linux・macOS・Android 向けのライブラリだけで、Windows と iOS 向けには入りません。
- オブジェクトは、GC で回収されるときに（`java.lang.ref.Cleaner`）コア側の参照を手放します。`AutoCloseable` なので、`close()` や `use { }` で先に手放すこともできます。手放した後に使うと `IllegalStateException` です（別のスレッドで呼び出し中のオブジェクトを `close()` しないでください）。同じ Ruby オブジェクトかどうかは `sameObject` で調べます。Ruby の継承は Kotlin のクラスの継承になり、親の型で返ったものも実際のクラスのオブジェクトです（`is` / `as` が使えます）。
- **ブロック**は、最後の引数の Kotlin のラムダ（`(Long) -> Unit` などの関数型）です。呼び出したスレッドで、呼び出しの間だけ呼ばれます。外の変数をそのまま書き換えてよく、中からコアを呼ぶこともできます（入れ子のブロックも）。ラムダが投げたものは Ruby の例外になり（`SpinelException` はそのクラス、それ以外は `RuntimeError`）、呼び出しが失敗したら元のものが投げ直されます。

  ```kotlin
  var sum = 0L
  Blk.eachN(4) { i -> sum += i }
  bag.countIf(2) { name, k -> name.length + k > 6 }
  ```

- **保存して後で呼ぶ Proc** の引数も、Kotlin の関数型です（nil 許容なら `((Long) -> Unit)?`）。コアが保存し、後の呼び出しの中や、コアの Thread から呼ばれます。コアが Proc を手放すと、ラムダへの参照も外れます。コアの Thread（JVM のスレッドではない）から呼ばれたときは、グルーが用意する JVM のスレッド（`spinbind-jni`）で実行し、コアの Thread はその間待ちます。
- **Proc を返すメソッド**は、`<Owner><Method>Proc` クラス（`MakerAdderProc` など）を返します。関数のように呼べ（`add5(10)`。`operator fun invoke`）、GC で回収されるか `close()` で手放します。
- **JVM（Linux・macOS）**: `bindings/kotlin/src` をソースに加え、`java -Djava.library.path=bindings/native/<rid>` のように、ネイティブライブラリの場所を JVM に教えてください。
- **Android**: `platforms` に `"android"` を足すと、`bindings/kotlin/jniLibs/<ABI>/lib<lib>.so` もできます。アプリのモジュールの `build.gradle.kts` で、ソースと jniLibs に加えてください。

  ```kotlin
  android {
      defaultConfig { minSdk = 34 }
      sourceSets["main"].kotlin.srcDir("../../bindings/kotlin/src")
      sourceSets["main"].jniLibs.srcDir("../../bindings/kotlin/jniLibs")
  }
  ```

- 確認は、Linux の JVM と、Android のエミュレーター（API 34、x86_64。CI）の上で e2e のアプリを動かして行っています（`scripts/e2e.sh kotlin` と `android-run`）。Android のアプリ（APK）に組み込んだ形や、実機では確かめていません。

#### C（ほかの言語から使う場合）

`bindings/native/<lib>.h` の関数は、すべて次の形をしています。

```c
/* 戻り値: 0 = 成功、1 = 例外（spb_err に内容） */
int32_t spb_<lib>_<module>_<method>(<引数...>, <出力...>, spb_error *spb_err);
```

- **引数**: String は `(const uint8_t *, size_t)`、配列は `(ptr, len)`、String の配列は `(ptrs, lens, len)` で渡します。Hash はキーの列と値の列、および要素数で渡します。nil 許容の引数には、末尾に `uint8_t <name>_nil` が付きます。
- **戻り値**: 出力引数 `spb_out` に書き込まれます（Hash は `spb_out_keys` と `spb_out_vals`）。nil 許容の戻り値には `spb_out_nil` が付きます。
- **解放**: 受け取った `spb_bytes` / `spb_list` の `ptr` は `spb_<lib>_free` で解放します。String の配列は1回で全体を解放できます。例外の内容は `spb_<lib>_error_free` で解放します。
- **オブジェクト**: `void *` のハンドルで受け渡します（nil は `NULL`）。関数名は `spb_<lib>_<class>_new`、`spb_<lib>_<class>_<method>` で、インスタンスメソッドの第1引数はレシーバです。戻り値で受け取ったハンドルは参照を1つ持っているので、使い終わったら `spb_<lib>_release` で手放します。複製するときは `spb_<lib>_retain` で参照を増やします。オブジェクトの配列は、引数ならハンドルの配列と要素数（`void *const *`, `size_t`）で渡し、戻り値なら `spb_list`（`void *` の配列）で受け取ります。受け取った各ハンドルは 1 つずつ `spb_<lib>_release` し、配列自体は `spb_<lib>_free` で解放します。オブジェクトを値にする Hash も同じで、値はハンドルの配列になります。手放したハンドルを渡すと `ArgumentError` になります。ハンドルのクラスも確かめるので、別のクラスのハンドルを渡すと `TypeError`（`Item expected but got TodoList` など）になります。子クラスのハンドルは、親クラスの型の引数に渡せます。ハンドルの実際のクラスは `spb_<lib>_class_of`（一番近い公開クラスの番号。番号はヘッダの `spb_<lib>_class_<Cls>`）で、親子関係は `spb_<lib>_is_a(handle, cls)` で調べられます。ただし、手放した後に GC で回収されたオブジェクトのアドレスが別のオブジェクトに再利用されると、古いハンドルがその別のオブジェクトを指してしまいます。手放したハンドルは使わないでください（Rust と C# のバインディングでは、型の仕組みでこれが起きないようにしています）。
- **スレッド**: 呼び出しはライブラリ内部で直列化されるので、どのスレッドから呼んでも構いません。初期化（コアのトップレベルの実行）は、最初の呼び出しのときに自動で行われます。
- **スレッドを使うコア**: コアが `Thread` / `Mutex` / `Queue` などを使う場合も、ホストからの呼び方は同じです（「[スレッドを使うコア](#スレッドを使うコア)」）。
- **Proc（保存して後で呼ぶもの）**: Proc 型の引数は、関数ポインタ（`spb_<lib>_<module>_<method>_<name>_proc`。形はブロックの関数と同じ）、`void *<name>_ctx`、`spb_release_fn <name>_release`（`void (*)(void *ctx)`）の 3 つで渡します。コアが Proc を手放した後（GC で回収されたとき）か、呼び出しが Proc を渡す前に失敗したとき、`<name>_release(<name>_ctx)` が 1 回だけ呼ばれます。どのスレッドで呼ばれるかは決まっていません。プロセスの終了中は呼ばれません。nil 許容の Proc に nil を渡すときは、3 つとも `NULL` にします。
- **Proc を返す関数**: 戻り値は返した Proc の番号（`int64_t`。nil なら 0）です。`spb_<lib>_<module>_<method>_proc_call(番号, <引数...>, <出力...>, spb_err)` で呼び、使い終わったら `spb_<lib>_<module>_<method>_proc_drop(番号, spb_err)` で手放します。手放した番号を呼ぶと `NoMethodError` になります。
- **ブロック**: ブロックを取る関数は、出力の前に `spb_<lib>_<module>_<method>_block spb_blk, void *spb_blk_ctx` を取ります。ブロックの関数は `int32_t (*)(void *ctx, <引数...>, <出力>, spb_error *err)` の形で、0 を返すと成功、1 を返すと例外です。引数の型は `int64_t` / `double` / `uint8_t` / `(const uint8_t *, size_t)` / `void *`（オブジェクト。呼び出しの間だけ借りたハンドルなので、残すなら `spb_<lib>_retain` する）です。出力（ブロックの戻り値）は `int64_t *` / `double *` / `uint8_t *` / `spb_bytes *` です。文字列の戻り値と、例外の `cls` / `msg` は `spb_<lib>_alloc` で確保して書きます（shim がコピーして解放します）。例外は Ruby の例外として raise され、Ruby 側で rescue されなければ、呼び出し全体が同じクラスとメッセージの例外で失敗します。

## アーキテクチャ

spinbind は、Spinel がライブラリ用に出力する C を、ほかの言語から安全に呼べる平坦な C ABI で包み、その上に各言語のバインディングを生成します。

```
core/*.rb + spin.toml [spinbind]
   │
   │ 1. 設定を読む（spinbind/config.rb、toml.rb）
   ▼
ファサード（build/spinbind/spinbind_facade.rb）          ← classes やブロックがあるときだけ
   │ 2. spinel --ext-class でクラスの public メソッドを調べ、
   │    new とインスタンスメソッドを型付きのモジュール関数として包む（facade.rb）
   ▼
spinel -c --ext-entry ... --print-build                 → <lib>_core.c、契約ヘッダ <lib>_core.h、ビルド材料
spinel --emit-types --ext-entry ...                     → メソッドの定義場所と推論された型（JSON）
   │ 3. 契約ヘッダ（C の型）、--emit-types（定義場所）、定義直前の inline RBS（Ruby の型）を
   │    突き合わせて中間表現（IR）を作る（contract.rb、emit_types.rb、rbs.rb、types.rb、ir.rb）
   │    名前の衝突は生成の前にまとめて調べる（name_check.rb）
   ▼
IR ──┬─ shim（平坦な C ABI。generator/shim.rb）＋ Kotlin の JNI のグルー（generator/kotlin.rb）
     │     │ 4. Spinel ランタイムとまとめてプラットフォームごとにビルド（native.rb、platform/*.rb）
     │     ▼
     │   bindings/native/<rid>/（.so / .a / .dll / .dylib）と <lib>.h
     │
     └─ 5. 各言語のバインディング（generator/rust.rb、csharp.rb、swift.rb、ruby.rb、kotlin.rb）
           → bindings/rust、csharp、swift、ruby、kotlin
```

### 構成要素

| 要素 | 役割 |
|---|---|
| ファサード | `spinel --ext-entry` が公開できるのはモジュールの `def self.xxx` だけです。クラスの `new` とインスタンスメソッド、ブロックを取るメソッドを公開するために、それらを型付きのモジュール関数で包んだ Ruby を生成し、spinel の入口にします |
| 契約ヘッダと IR | spinel が出力する契約ヘッダ（`sp_int sp_Hoge_s_add(sp_int lv_a, sp_int lv_b);` のような宣言）の C の型と、inline RBS の Ruby の型を突き合わせます。食い違いや未対応の型は、メソッド名付きでエラーにします。nil 許容かどうかは、契約ヘッダでも `--emit-types` でも区別できないので、inline RBS を正とします。各生成器は IR だけを見ます |
| shim | ホストから見える型を、C の基本型・ポインタ・長さだけにします。Spinel ランタイムの型（`sp_String` など）、GC、例外（setjmp / longjmp）は、すべて shim の中で扱います |
| 言語ごとの生成器 | shim の C ABI を、各言語の慣習に合った API（Rust の `Result`、C# の例外と `IDisposable`、Swift の `throws`、Ruby の元の形、Kotlin の `AutoCloseable`）で包みます。Rust・C#・Swift・Ruby は、各言語の FFI（Rust の `extern "C"`、C# の P/Invoke、Swift の C モジュール、Ruby の ffi gem）で shim を直接呼びます。Kotlin だけは、spinbind が生成した JNI のグルー（C）をネイティブライブラリに一緒にリンクします |
| プラットフォーム | 拡張子・リンクのフラグ・公開シンボルの制御など、OS ごとの違いを `spinbind/platform/*.rb` に分けています |

### 実行時のしくみ

- **呼び出しの直列化**: shim は呼び出しをグローバルな mutex で 1 本ずつにします（`concurrent` のときは Spinel の Thread の pool で実行します）。そのため、ホストのどのスレッドから呼んでも構いません。
- **初期化**: コアのトップレベルは、最初の呼び出しのときに 1 回だけ実行します。初期化で raise した場合は、以後の呼び出しはその例外を返します。
- **値の受け渡し**: 引数は shim の中で Spinel の値に組み立て、呼び出しの間は GC の root に登録します。戻り値は、GC のヒープから `malloc` した領域にコピーして返します（ホストが `spb_<lib>_free` で解放します）。オブジェクトは、参照を数えるハンドルで受け渡し、ホストが持っている間は GC の root に置きます。
- **例外**: Spinel の raise は、shim の中で止めて `spb_error`（クラス名とメッセージ）にします。各言語のバインディングが、それを言語の例外やエラーの値にします。
- **スレッドを使うコア**: ディスパッチスレッドがすべての呼び出しを実行し、ホストのスレッドは Spinel に触れません（「[スレッドを使うコア](#スレッドを使うコア)」）。
- **公開シンボル**: ネイティブライブラリが公開するのは `spb_<lib>_*`（Kotlin の共有ライブラリでは、JNI の `Java_*` も）だけです。Spinel ランタイムのシンボルは、ライブラリの中に隠します。

### ランタイムのクロスビルド

Linux 以外のプラットフォーム向けには、Spinel のランタイムを Spinel のソースからビルドし直します（Windows は mingw-w64、iOS は Xcode の clang、Android は NDK の clang でクロスビルド。macOS は `-fno-common` を付けて作り直します）。

- Spinel のソースは、作業ツリーの未コミットの変更も含めたスナップショット（`git stash create`）を作業ディレクトリへ展開してビルドします。作業ツリーには触れません。
- 結果は `~/.cache/spinbind/spinel-<kind>/` にキャッシュします（初回のみ。Windows 用で 1 分程度）。Spinel のリビジョンが変わると作り直し、古いキャッシュは新しい順に 3 つまで残します。
- 同時に実行した spinbind どうしでは、ロックを取ってビルドを 1 つずつ行います。
- Windows では、Spinel の例外を実装している setjmp / longjmp に、CRT のものもコンパイラの組み込み版も使わず、spinbind が DLL に入れる小さな実装を使います。UCRT の longjmp は、.NET のように CFG（Control Flow Guard）が有効なプロセスで、mingw 製 DLL への longjmp を不正として強制終了させます。また clang 18 の組み込み版は、Windows x64 で一部の関数のフレームポインタを誤って保存します。

## spinbind の留意事項

### 制限事項

- 公開できるのは、トップレベルのモジュールの `def self.xxx` と、トップレベルのクラスだけです（`A::B.m` は spinel の `--ext-entry` が対応していません）。
- 省略可能引数、可変長引数、キーワード引数のあるメソッドは公開できません。
- ブロックを取る Proc（`^(T) { ... } -> U`）は、引数にも戻り値にもできません。
- 引数を破壊的に変更するメソッドは、spinel がコンパイルを拒否します（値はコピーで渡るので、変更しても呼び出し側には届きません）。
- C を同梱する spin パッケージ（`[package] sources`）に依存するコアは、ビルドできません（パッケージ名とファイル名を出して止まります）。spin はパッケージの C を実行ファイル向けにしかコンパイルしないので、共有ライブラリ用の位置独立コード（`-fPIC`）や Windows 向けのオブジェクトが無いためです。C を同梱しないパッケージに替えるか、その C のライブラリ（SDL など）はホスト（Rust / C#）から直接使ってください。Spinel に同梱のパッケージ（json など）は、Linux 向けなら使えます（`make runtime-pic` が位置独立版を作ります）。
- macOS 向けのネイティブライブラリは、macOS の上でしかビルドできません（Linux からのクロスビルドはしません）。
- Windows 向けのネイティブライブラリは、Linux（WSL を含む）の上でしかビルドできません。

### スレッドを使うコアの注意

- ライブラリは一度読み込むと外れません（Linux は `-z nodelete`、Windows は DLL を固定）。ディスパッチスレッドとコアの Thread を止める手段が無いためで、`dlclose` / `FreeLibrary` しても何も起きません。
- fork した子プロセスからは呼べません（Linux）。子プロセスにはディスパッチスレッドが無いので、呼ぶと `ThreadError` が返ります。fork する前に一度も呼んでいなければ、子プロセスでも使えます。
- プロセスが終了するときは、コアの Thread も一緒に終わります（Ruby のプログラムが終わるときと同じです）。終了の処理中にほかのスレッドから呼ぶことは避けてください。

### モバイル向け（アルファ版）

iOS と Android 向けは、ビルドと一部の確認だけを行っている段階です。生成するものや使い方は、今後変わることがあります。

| | 作るもの | 使える言語 | 確認していること |
|---|---|---|---|
| iOS | 実機用とシミュレーター用の静的ライブラリ（arm64） | Swift、C | GitHub Actions の iOS シミュレーターで C と Swift のアプリを動かす。実機はリンクまで |
| Android | arm64-v8a 用と x86_64 用の共有ライブラリ（Kotlin の JNI のグルー入り） | Kotlin（アルファ版）、C | GitHub Actions の Android エミュレーター（API 34、x86_64）で C と Kotlin のアプリを動かす（Kotlin は APK にせず `app_process` で）。arm64-v8a はリンクまで。実機では確かめていません |

iOS 向けの補足:

- 静的ライブラリだけで、対象の言語は Swift と C です（Rust と C# の iOS 向けは生成しません）。
- シミュレーター用は Apple Silicon の Mac の上のもの（arm64）だけで、Intel Mac の上のシミュレーター（x86_64）は対象外です。Xcode でシミュレーターを選んで実行する（Debug）ぶんには問題ありませんが、x86_64 も含めてビルドする指定（`xcodebuild -destination 'generic/platform=iOS Simulator'` や、シミュレーター向けの Release のビルド）ではリンクに失敗します。その場合はアプリのビルド設定で `EXCLUDED_ARCHS[sdk=iphonesimulator*] = x86_64` にしてください。
- iOS のアプリはサンドボックスの中で動くので、コアの中で別のプロセスを起こすもの（`system`、バッククォート、`fork` など）は失敗します。

Android 向けの補足:

- **最小の API レベルは 34（Android 14）** です。Spinel のランタイムが、それより前の Android の libc（bionic）に無い関数（`__freadahead` など）を使うためです。
- 共有ライブラリは、16 KB のページサイズの端末でも読み込めるようにリンクします（Google Play の要件）。
- `String#crypt` は使えません（bionic に `crypt` がありません）。使うとリンクに失敗します。
- iOS と同じく、Spinel 同梱のパッケージの C（json など）を使うコアはビルドできません。
- Android のアプリもサンドボックスの中で動くので、コアの中で別のプロセスを起こすものは失敗することがあります。

## 開発者向けガイド

```sh
# ユニットテスト（spin test。期待出力は test/*.rb.expected）
spin test

# 結合テスト: examples/core と test/e2e/*_core から生成し、
# C（.so / .a / dlopen / Windows DLL）・Rust・C#・Swift・Ruby・Kotlin のアプリで期待出力と比較する
SPINEL_PATH=~/src/github.com/waka/spinel scripts/e2e.sh

# 段階を指定して、その段階だけを流す（gen 以外は生成済みのバインディングを使う）
scripts/e2e.sh gen swift

# Windows 側で手動確認するために、C# のアプリと DLL をコピーする
scripts/export-windows-check.sh /mnt/c/Users/<name>/spinbind-check
```

`scripts/e2e.sh` は、段階を指定しなければ全部を流します。`gen`（全部のコアの生成。spinbind を 1 回だけビルドして、各コアのディレクトリで動かす）と `c` を順に実行し、残りの `rust` / `rust-win`（Windows の cargo）/ `rust-xgnu`（Linux から Windows 向けのクロスビルド）/ `csharp` / `swift` / `ruby` / `kotlin` / `android`（Kotlin を生成するコアを Android 向けに `build/android/` へ生成して、NDK でリンクする）を並列に走らせます。`android-run`（`android` の生成物を、adb でつないだ端末の上で動かす）は、指定したときだけ流します。

`scripts/e2e.sh` の各段階は、それぞれの環境があるときだけ実行されます。Windows で動かす Rust / C# のアプリの一覧は `scripts/apps.sh` にあり、`e2e.sh` と `export-windows-check.sh` の両方がこれを使います。

- **Windows DLL**: mingw-w64 と WSL 相互運用が必要です。
- **C#**: .NET 10 SDK が必要です。WSL に無ければ、Windows 側の `dotnet.exe` を使います。
- **macOS**: `scripts/e2e-macos.sh` が同じことを macOS で確かめます（C の静的ライブラリ / dylib / dlopen、Rust、Swift、C#。iOS は C と Swift のアプリを iOS シミュレーターで動かし、実機用はリンクまで）。
- **Ruby**: `ruby` があれば実行します。ffi gem が無ければ `~/.cache/spinbind/ruby-gems` に入れて使います（手元の Ruby の環境は変えません）。
- **Kotlin**: 生成に JDK（`JAVA_HOME` か PATH の `javac`）が必要です。`kotlinc`（PATH か環境変数 `KOTLINC`）と `java` があれば、Linux の JVM でアプリを動かして確かめます。
- **Android**: `ANDROID_NDK_HOME` か `ANDROID_NDK_ROOT` があれば、Kotlin を生成するコアを Android 向けに生成し、C のアプリを両方の ABI でリンクして、公開シンボル・16 KB のアラインメント・jniLibs を確かめます（`android`）。`android-run` は、adb でつないだ端末（エミュレーターでも可）に C のアプリと、Kotlin のアプリ（kotlinc で jar にし、D8 で dex にしたもの）を送り、`app_process` で動かして期待出力と比べます。adb・kotlinc・java と、D8 の入った `r8.jar`（環境変数 `R8_JAR`。Google の Maven の `com.android.tools:r8`）が必要です。
- **Swift**: `swift` が PATH にあるか、swiftly で `~/.local/share/swiftly` に入れてあれば、Linux で `swift run` して確かめます。

### CI

- `.github/workflows/ci.yml`（Linux）: `gen` のジョブで Spinel をビルドして全部のコアを生成し、その生成物を言語ごとのジョブ（`c` / `rust` / `csharp` / `swift` / `ruby` / `kotlin`）で並列に確かめます。`android` は Spinel のソースが要るので、`gen` のジョブの中で行います。その生成物を、`android` のジョブが Android のエミュレーター（API 34、x86_64）の上で動かします（`android-run`）。
- `.github/workflows/macos.yml`（macOS）: `scripts/e2e-macos.sh` を実行します。
- 使う Spinel は、両方のワークフローの `SPINEL_COMMIT` で固定しています。上げるときは、手元で e2e を流してから変えてください。

### ディレクトリ構成

| ディレクトリ | 内容 |
|---|---|
| `spinbind/` | 本体（設定、解析、ファサード、IR、ネイティブビルド） |
| `spinbind/generator/` | 生成器（shim、Rust、C#、Swift、Ruby、Kotlin） |
| `spinbind/platform/` | プラットフォームごとのビルド規則（Linux、Windows、macOS、iOS、Android、ランタイムのクロスビルド） |
| `test/` | ユニットテスト |
| `test/e2e/` | 結合テスト用のコアとアプリ（`*_kotlin` は Kotlin のアプリ。`kinds_*`: 全種類の型、`objs_*`: クラスとオブジェクト、`thr_*`: スレッドを使うコア、`inh_*`: 継承、`blk_*` / `blkt_*`: ブロック、`cb_*` / `cbt_*`: 保存して後で呼ぶ Proc、`conc_*`: `concurrent`） |
| `examples/` | 使用例（コア、生成物、C / Rust / C# / Swift / Ruby / Kotlin のアプリ。「[使用例](#使用例)」） |
| `scripts/` | 結合テストと補助スクリプト |

## ライセンス

MIT（[LICENSE](LICENSE)）
