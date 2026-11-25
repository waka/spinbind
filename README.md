# spinbind

English | [日本語](README_ja.md)

spinbind generates bindings that let Rust, C#, Swift, Ruby and Kotlin call logic written with [Spinel](https://github.com/matz/spinel) (an AOT compiler for Ruby).

## Contents

- [What spinbind does](#what-spinbind-does)
- [Requirements](#requirements)
  - [Common](#common)
  - [For Linux apps](#for-linux-apps)
  - [For macOS apps](#for-macos-apps)
  - [For Windows apps](#for-windows-apps)
  - [For iOS and Android apps (alpha)](#for-ios-and-android-apps-alpha)
  - [For Rust, C#, Swift, Ruby, Kotlin and C](#for-rust-c-swift-ruby-kotlin-and-c)
- [Usage](#usage)
  - [Setup](#setup)
  - [Examples](#examples)
  - [Command](#command)
  - [The `[spinbind]` section](#the-spinbind-section)
  - [Types](#types)
  - [Classes and objects](#classes-and-objects)
  - [Blocks](#blocks)
  - [Stored Procs](#stored-procs)
  - [Cores that use threads](#cores-that-use-threads)
  - [Async calls](#async-calls)
  - [Generated files](#generated-files)
  - [Using the bindings](#using-the-bindings)
- [Architecture](#architecture)
- [Caveats](#caveats)
- [Developer guide](#developer-guide)
- [License](#license)

## What spinbind does

Spinel compiles Ruby code to native code. spinbind turns that code (the "core") into an ordinary library that apps written in other languages can call. The idea is to write the logic once in Ruby and use it from Linux, macOS and Windows apps, and from iOS and Android apps.

List the methods to publish in `spin.toml` and run `spin run spinbind`. It generates all of the following at once:

- Native libraries (Linux: `.so` / `.a`, Windows: `.dll`, macOS: `.dylib` / `.a`, iOS: `.a`, Android: `.so`) and a header for a flat C ABI
- A Rust crate
- A C# project
- A Swift package (SwiftPM; Linux, macOS and iOS)
- A Ruby gem (called from CRuby through the ffi gem)
- Kotlin sources (JNI; Android and the JVM; alpha)

What can cross between the core and the app:

- Calls to module functions (`def self.xxx`). Arguments and return values can be Integer / Float / bool / String / nilable / arrays / Hashes
- Class instances (`new`, instance methods, class methods, inheritance)
- Blocks (used up within the call), Procs that the core stores and calls later, and Procs that the core returns
- Ruby exceptions (they become each language's exceptions or error values)
- Cores that use threads (`Thread` / `Mutex` / `Queue`), and running host calls concurrently (`concurrent`)
- Async versions of functions for Swift and C#

The iOS and Android targets and Kotlin are **alpha** (see [Caveats](#mobile-alpha)).

spinbind itself does not use CRuby (it is compiled by Spinel and runs as a native program). The Ruby bindings are for using a library written with Spinel from a CRuby app.

An example project layout:

```
your-project/
  core/                  ← the core written with Spinel (a spin package)
    spin.toml            ← add a [spinbind] section
    hoge_core.rb
    hoge_core/*.rb
    bin/spinbind.rb      ← a two-line wrapper
  bindings/              ← generated
    native/
    rust/
    csharp/
    swift/<Module>/
    ruby/
    kotlin/
  app/
    rust/                ← uses bindings/rust as a path dependency
    csharp/              ← uses bindings/csharp as a project reference
    swift/               ← uses bindings/swift/<Module> as a path dependency
    ruby/                ← uses bindings/ruby through a Gemfile path
```

## Requirements

### Common

| Requirement | Notes |
|---|---|
| Spinel (`spinel` and `spin`) | `spinel 2026.10.25+7675` (commit [ff8ee97e2](https://github.com/matz/spinel/commit/ff8ee97e214f33fc1f5b9d6226f18e6c15aa6893), which merged #12504) or later. CI checks `2026.10.25+7754` (commit [b535b42d1](https://github.com/matz/spinel/commit/b535b42d139a6dc9edfe9b9c10e08fb2149fe481); `SPINEL_COMMIT` in `.github/workflows/ci.yml`). Earlier versions are not checked |
| Spinel's PIC runtime | Build it with `make runtime-pic` in the Spinel source. After updating Spinel, run `make && make runtime-pic` again (spinbind warns when `spinel` or the runtime is older than the runtime headers) |
| A C compiler (`cc`), `objcopy` / `ar` (binutils) | Used to build the native libraries |

Native libraries are built for each OS the app runs on. Where each one can be built (the names go in `[spinbind] platforms`):

| OS the app runs on | `platforms` | Built on |
|---|---|---|
| Linux | `"linux"` | Linux |
| macOS | `"macos"` | macOS |
| Windows | `"windows"` | Cross-built on Linux (including WSL) |
| iOS (alpha) | `"ios"` | Cross-built on macOS (Apple Silicon) |
| Android (alpha) | `"android"` | Cross-built on Linux or macOS |

Platforms that the current host cannot build are skipped with a warning, so the same `spin.toml` works on both Linux and macOS.

### For Linux apps

Only the [common](#common) requirements are needed to build on Linux (`platforms = ["linux"]`, the default). x64 and arm64 are supported.

### For macOS apps

Build on macOS (add `"macos"` to `platforms`). spinbind does not cross-build for macOS from Linux.

- macOS with the Xcode command line tools (`cc`, `ld`, `ar`), and `make`
- The Spinel source (a git repository). Build Spinel on macOS as well
- spinbind rebuilds Spinel's runtime for macOS from the source and caches it (first time only), adding `-fno-common` so that the runtime's symbols can be hidden in the static library
- Xcode (`xcodebuild`) is needed to put an xcframework into the Swift package

macOS is checked only on GitHub Actions' macos-latest (Apple Silicon), not on Intel Macs.

### For Windows apps

The Windows DLL is cross-built with mingw-w64 on Linux, including WSL (add `"windows"` to `platforms`). Running spinbind on Windows itself is not supported. On a Windows machine, WSL is the easiest way:

1. Run `spin run spinbind` in WSL to generate `bindings/native/win-x64/<lib>.dll` and the bindings for each language
2. Build the Windows app (C#, Rust and so on) against the generated bindings. C# copies the DLL into the app's output directory automatically, and Rust copies it into `target/` at build time

What WSL (Linux) needs:

- mingw-w64 (`sudo apt install --no-install-recommends gcc-mingw-w64-x86-64-posix`), `make` and `flock` (util-linux)
- The Spinel source (a git repository). spinbind builds Spinel's runtime for Windows from it automatically, the first time only (about a minute)
- clang and lld (`sudo apt install clang lld`; recommended). spinbind uses clang when they are present. Ubuntu's mingw GCC 13 compiles thread-local variables to emutls (a function call on every access), which makes cores that use threads more than 3× slower than with clang and Windows' native TLS (about 175 ns versus 50 ns per iteration of an allocation-heavy loop). Cores without threads run at about the same speed. The mingw-w64 package is still needed with clang, which uses its headers and libraries

Windows itself only needs what the app's language needs (the .NET 10 SDK for C#, Rust from rustup for Rust). The DLL depends only on DLLs that ship with Windows (including the UCRT), so no other runtime is needed.

### For iOS and Android apps (alpha)

| | Built on | Requirements |
|---|---|---|
| iOS (`"ios"`) | An Apple Silicon Mac | Xcode (the iOS and iOS Simulator SDKs), `make`, the Spinel source (a git repository; the iOS runtime is built from it) |
| Android (`"android"`) | Linux or macOS | Android NDK r26 or later (checked with r30; set `ANDROID_NDK_HOME` or `ANDROID_NDK_ROOT`), `make`, the Spinel source (a git repository; the Android runtime is built from it) |

iOS supports Swift and C, and Android supports Kotlin and C. See [Mobile (alpha)](#mobile-alpha) for the limitations.

### For Rust, C#, Swift, Ruby, Kotlin and C

| Language | Requirements |
|---|---|
| Rust | Rust (cargo) |
| C# | .NET 10 SDK |
| Swift | Swift 5.9 or later (checked with 6.4.3; on Linux, [swiftly](https://www.swift.org/install/linux/) can install it) |
| Ruby | CRuby 3.1 or later and ffi gem 1.15 or later (checked only with the latest stable Ruby, 4.0, and ffi 1.17). Neither a C compiler nor Spinel is needed |
| Kotlin (alpha) | Generating needs a JDK (`jni.h`, for building the JNI glue that goes into the Linux and macOS libraries; found through `JAVA_HOME` or `javac` on PATH; checked with 21). Using the bindings needs Kotlin 2.x and Java 9 or later (they use `java.lang.ref.Cleaner`; checked with 2.4.21). Android-only builds need no JDK |
| C | A C compiler. Use the generated header `bindings/native/<lib>.h` and the libraries |

Only the languages listed in `targets` are generated. Generating does not need the language's toolchain (except the JDK for Kotlin).

## Usage

### Setup

#### 1. Add spinbind to the core's dependencies

```toml
# core/spin.toml
[dependencies]
spinbind = { git = "https://github.com/waka/spinbind" }   # or { path = "../spinbind" }
```

To pin a version, give a tag as `ref` (for example `{ git = "https://github.com/waka/spinbind", ref = "v0.1.0" }`).

#### 2. Add `bin/spinbind.rb`

```ruby
# core/bin/spinbind.rb
require "spinbind"
Spinbind.run(ARGV)
```

spin cannot run a dependency's executables directly, so spinbind is started from the core's own `bin/`.

#### 3. Write the `[spinbind]` section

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

#### 4. Annotate the published methods with inline RBS

```ruby
# core/hoge_core.rb
module Hoge
  #: (Integer, Integer) -> Integer
  def self.add(a, b) = a + b

  #: (String) -> String
  def self.greet(name) = "Hello, " + name + "!"
end
```

#### 5. Generate

```sh
cd core
spin run spinbind
```

Then reference the generated `bindings/` from the app (see [Using the bindings](#using-the-bindings)).

### Examples

`examples/` holds a complete, working example. `examples/core` is the core and `examples/app/<language>/` are apps that use it (C / Rust / C# / Swift / Ruby / Kotlin). All the apps do the same thing, so they show how each language writes it. Each app's expected output is in its `expected.txt`.

| Core | Features used |
|---|---|
| `hoge_core.rb`, `hoge_core/text.rb` (the `Hoge` module) | Module functions, Integer / Float / bool / String / nilable, arrays, Hashes, exceptions, calls from several threads |
| `hoge_core/todo.rb` (`TodoList` and `TodoItem`) | Classes and `new`, passing objects and arrays of them, a block (`each_pending`), a stored Proc (`on_change`, called on every `add` and `complete`), a built-in exception class (`KeyError`) |

```kotlin
// From examples/app/kotlin/Main.kt
TodoList("home").use { list ->
    list.onChange { event, item -> println("change: $event ${item.title()}") }
    val milk = list.add("milk")
    list.complete(milk.id())
    val n = list.eachPending { item -> println("pending: #${item.id()} ${item.title()}") }
}
```

To show each feature in detail, the sections below also use the cores from the end-to-end tests (`test/e2e/*_core`).

### Command

```
spin run spinbind [-- OPTIONS]
```

Arguments for `spin run` go after `--` (for example `spin run spinbind -- --dump-ir`).

| Option | Meaning |
|---|---|
| (none) | Analyze, then generate the native libraries and the bindings for `targets` |
| `--dump-ir` | Print the analysis (each method's argument and return types, C types and annotation locations). Also generates |
| `--no-build` | Analyze only; generate neither native libraries nor bindings. Combine with `--dump-ir` to check types |
| `-h`, `--help` | Show help |

spinbind looks for `spin.toml` upward from the current directory, so it can be run from anywhere inside the core.

#### Environment variables

| Variable | Meaning |
|---|---|
| `SPINEL_PATH` | The `spinel` executable or a directory containing it (a checkout with `bin/` also works). Defaults to a search of `PATH`. `spin` is looked for in the same directory as `spinel` |
| `SPINEL_HDR_DIR` | The `lib` directory of the Spinel runtime. Defaults to a path derived from the location of `spinel` |
| `CC` | The C compiler for Linux (default: `cc`). As with `make`, it may include arguments, as in `ccache cc` (paths containing spaces are not supported) |
| `SPINBIND_MINGW_CC` | The C compiler for Windows. Defaults to clang (`--target=x86_64-w64-mingw32`) when `clang` and `ld.lld` are present, otherwise `x86_64-w64-mingw32-gcc-posix`. May include arguments, like `CC` |
| `SPINEL_WINDOWS_RUNTIME_DIR` | A directory with Spinel cross-built for Windows. When unset, spinbind builds and caches one (see [Architecture](#cross-building-the-runtime)) |
| `JAVA_HOME` | The JDK directory (with `"kotlin"` in `targets`, its `include/jni.h` is used to build the JNI glue for Linux and macOS). When unset, it is found from `javac` on PATH |
| `ANDROID_NDK_HOME` / `ANDROID_NDK_ROOT` | The Android NDK directory (used with `"android"` in `platforms`; `ANDROID_NDK_HOME` is checked first) |
| `XDG_CACHE_HOME` | The cache location (default: `~/.cache`). The Spinel runtimes that spinbind builds for Windows, macOS, iOS and Android go in `spinbind/spinel-windows/`, `spinbind/spinel-macos/`, `spinbind/spinel-ios/` and `spinbind/spinel-android/` |
| `SPINBIND_VERBOSE` | When not empty, print the external commands that are run |

### The `[spinbind]` section

| Key | Default | Meaning |
|---|---|---|
| `entries` | `[]` | Module functions to publish, written as `"Module.method"` (the same format as `[ext] entries` for `spin ext`). Only `def self.xxx` methods |
| `classes` | `[]` | Classes whose instances cross the boundary. `new` and the public instance methods are published (see [Classes and objects](#classes-and-objects)). At least one of `entries` and `classes` is required |
| `entry` | `"<package name>.rb"` | The entry file passed to spinel. Every published method must be reachable from it through `require` |
| `out` | `"bindings"` | The output directory (relative to `spin.toml`) |
| `targets` | `["rust", "csharp"]` | The bindings to generate (`"rust"` / `"csharp"` / `"swift"` / `"ruby"` / `"kotlin"`). `kotlin` is alpha |
| `platforms` | `["linux"]` | The platforms to build native libraries for (`"linux"` / `"windows"` / `"macos"` / `"ios"` / `"android"`). Where each can be built is shown in the table under [Requirements](#common) (`ios` and `android` are alpha). Platforms the current host cannot build are skipped with a warning |
| `concurrent` | `false` | Run host calls concurrently (`true`, or the maximum number of Threads). See [Running calls concurrently](#running-calls-concurrently-concurrent) |
| `lib` | package name | The native library name (`lib<lib>.so`, `<lib>.dll`) and the prefix of the C function names (`spb_<lib>_`) |

| Key | Default | Meaning |
|---|---|---|
| `[spinbind.rust] crate` | package name | The name of the generated Rust crate. `core` / `std` / `alloc` / `proc_macro` / `test` are not allowed |
| `[spinbind.csharp] namespace` | package name in PascalCase | The namespace of the generated C# code |
| `[spinbind.swift] module` | package name in PascalCase | The name of the generated Swift module (also the package name and the directory name `bindings/swift/<module>/`). The C header is imported as a module named `C<module>` |
| `[spinbind.ruby] module` | package name in PascalCase | The Ruby namespace that holds the published modules and classes (`HogeCore::Hoge.add`) |
| `[spinbind.ruby] gem` | package name | The name of the generated gem (the name to `require`; `bindings/ruby/<gem>.gemspec` and `lib/<gem>.rb`) |
| `[spinbind.kotlin] package` | the package name's letters and digits in lowercase (`hoge_core` → `hogecore`) | The package of the generated Kotlin code (join parts with `.`, as in `com.example.hogecore`; lowercase letters, digits and `_` only) |

spin itself ignores the `[spinbind]` section, so it does not affect `spin build` or `spin test`.

In `[package]`, `name` may contain only letters, digits, `_` and `-`, and `version` only letters, digits, `.`, `+` and `-` (they are embedded in the generated code).

### Types

Published methods must have an inline RBS annotation (`#: (argument types) -> return type`) on the comment line right before `def`.

| RBS | Rust argument | Rust return | C# argument | C# return |
|---|---|---|---|---|
| `Integer` | `i64` | `i64` | `long` | `long` |
| `Float` | `f64` | `f64` | `double` | `double` |
| `bool` | `bool` | `bool` | `bool` | `bool` |
| `String` | `&str` | `String` | `string` | `string` |
| `Array[Integer]` | `&[i64]` | `Vec<i64>` | `long[]` | `long[]` |
| `Array[Float]` | `&[f64]` | `Vec<f64>` | `double[]` | `double[]` |
| `Array[String]` | `&[S]` (`S: AsRef<str>`) | `Vec<String>` | `IReadOnlyList<string>` | `string[]` |
| `Hash[String, Integer]` | `impl IntoIterator<Item = (K, V)>` | `HashMap<String, i64>` | `IEnumerable<KeyValuePair<string, long>>` | `Dictionary<string, long>` |
| `Hash[String, String]` | same as above | `HashMap<String, String>` | same as above | `Dictionary<string, string>` |
| `Hash[Integer, Integer]` | same as above | `HashMap<i64, i64>` | same as above | `Dictionary<long, long>` |
| `Hash[Integer, String]` | same as above | `HashMap<i64, String>` | same as above | `Dictionary<long, string>` |
| `void` (return only) | — | `()` | — | `void` |
| A class in `classes` (e.g. `TodoList`) | `&TodoList` | `TodoList` | `TodoList` | `TodoList` |
| `Array[TodoList]` (an array of a class in `classes`) | `&[I]` (`I: Borrow<TodoList>`) | `Vec<TodoList>` | `IReadOnlyList<TodoList>` | `TodoList[]` |
| `Hash[String, TodoList]` (a Hash whose values are a class in `classes`) | `impl IntoIterator<Item = (K, V)>` (`K: AsRef<str>`, `V: Borrow<TodoList>`) | `HashMap<String, TodoList>` | `IEnumerable<KeyValuePair<string, TodoList>>` | `Dictionary<string, TodoList>` |
| `Hash[Integer, TodoList]` | `impl IntoIterator<Item = (K, V)>` (`K: Borrow<i64>`, `V: Borrow<TodoList>`) | `HashMap<i64, TodoList>` | `IEnumerable<KeyValuePair<long, TodoList>>` | `Dictionary<long, TodoList>` |
| `T?` (except `bool`) | `Option<T>` (*) | `Option<T>` | `T?` | `T?` |

Ruby passes the same types as the original Ruby (`Integer`, `Float`, `true` / `false`, `String`, `Array`, `Hash`, objects of the classes in `classes`, `nil`).

In Swift, `Integer` is `Int`, `Float` is `Double`, `bool` is `Bool`, `String` is `String`, arrays are `[T]`, Hashes are `[K: V]`, classes in `classes` are classes, and `T?` is an Optional (the same for arguments and return values). Only 64-bit platforms are supported for `Int`.

In Kotlin, `Integer` is `Long`, `Float` is `Double`, `bool` is `Boolean`, arrays are `List`, Hashes are `Map`, and nilable types are `T?`.

(*) In Rust, nilable `Array[String]` and Hash arguments become `Option<&dyn StrList>`, `Option<&dyn StrIntMap>` and so on. `None` needs no type annotation, and `Some(&...)` accepts a `Vec`, an array, a slice, a `HashMap`, a `BTreeMap` and so on directly. A nilable `Hash[String, TodoList]` argument is `Option<&[(&str, &TodoList)]>`, a nilable `Hash[Integer, TodoList]` argument is `Option<&[(i64, &TodoList)]>`, and an `Array[TodoList]?` argument is `Option<&[&TodoList]>` (pass them as in `Some(&[("a", &list)])`).

- Everything except objects of the classes in `classes` is copied at the boundary.
- Strings are passed as UTF-8. If Ruby returns bytes that are not valid UTF-8, the call fails with `EncodingError`.
- Hash keys are passed as C strings, so keys containing NUL are not supported.
- Returning a `Hash[Integer, TodoList]` whose keys do not fit in 64 bits raises `TypeError`.
- Types not in the table are errors. Symbols, nested arrays and `Hash[String, Float]`, for example, are not supported. For blocks, see [Blocks](#blocks).
- Arrays of objects cannot contain nil (a NULL handle in an argument, or a nil element in a return value, is an error).
- Argument names cannot start with `spb` (the generated code uses such names internally).
- Generated names that collide are all reported as errors before anything is generated. For example:
  - Two C function names are the same (`Foo.bar_baz` and `FooBar.baz`)
  - Two method names are the same after conversion (`empty?` and `is_empty` both become `is_empty` in Rust and `IsEmpty` in C#)
  - A name is one that the generated code uses (C#'s `Native`, Rust's `Error` and `fmt`, a class's `dispose` and `same_object`, and so on)
  - In C#, a method has the same name as its type (`Hoge.hoge`)
- Names that cannot be used in Rust even with `r#` (`crate` / `self` / `super` / `Self`) get a trailing `_` (`crate` becomes `crate_()`).

#### Example errors

spinbind reports every method it cannot publish at once (its messages are currently in Japanese):

```
spinbind: エクスポートできないメソッドがあります:
  E.noann: inline RBS 注釈がありません（spinel の推論では `#: (untyped, untyped) -> untyped`。nil を返しうるなら `?` を付けて def の直前に書いてください）
  E.badtype (core.rb:5) の引数 s: 型 `Symbol` はエクスポートできません（対応: ...）
  E.two (core.rb:13): RBS の引数は 2 個ですが、メソッドは 1 個です
  Kinds.bumped (kinds.rb:60) の戻り値: RBS は `Integer` ですが、spinel のコンパイル結果は `sp_oint` です
```

They say, in order: the annotation is missing (with the signature Spinel inferred); type `Symbol` cannot be exported; the RBS has 2 arguments but the method has 1; the RBS says `Integer` but Spinel compiled `sp_oint`. The last one is a value that Spinel's inference decided may be nil (a module's instance variable, for example). Change the annotation to `Integer?`, or write the code so the value cannot be nil.

### Classes and objects

Instances of the classes listed in `[spinbind] classes` can be passed between the core and the host (the app). The host holds references to Ruby objects and calls their methods.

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

  def secret = 42        # private methods are not published
end

module Shop
  #: (Item, Item?) -> Integer
  def self.total(a, b) = b.nil? ? a.price : a.price + b.price
end
```

- **What is published**: `new`, and every public instance method and class method (`def self.xxx`). Methods inherited from a parent class are published as the child class's methods too (the annotation of the defining class is used, and the parent class need not be in `classes`). If `initialize` is inherited, `new` takes the parent's `initialize` arguments. `initialize` and published methods need inline RBS (write `void` as `initialize`'s return type). Make methods you do not want to publish `private`.
- **Use in other types**: Classes in `classes` can also be arguments and return values of module functions and other methods (nilable `TodoList?` too).
- **Reference semantics**: As in Ruby, references are passed. All references to the same object share its state changes. When the same Ruby object comes back, it comes back as the same handle.
- **Lifetime**: While the host holds a reference, the object is protected from Ruby's GC. Once the last reference is released, it can be collected.

#### Rust

```rust
use objs::{shop, Item, TodoList};

let list = TodoList::new(3)?;            // TodoList.new
list.add("milk")?;                        // callable through &self
let items: Vec<String> = list.items()?;
let alias = list.clone();                 // another reference to the same Ruby object
assert!(alias.same_object(&list));
let apple = Item::new("apple", 120)?;
shop::total(&apple, None)?;
```

- Classes become structs at the crate root (`objs::TodoList`).
- `Drop` releases a reference and `Clone` adds one (the contents are not copied). Compare identity with `same_object`.
- They are `Send + Sync`, so they can be shared with `Arc` and called from several threads.

#### C#

```csharp
using ObjsCore;

using var list = new TodoList(3);         // TodoList.new
list.Add("milk");
string[] items = list.Items();
using var apple = new Item("apple", 120);
Shop.Total(apple, null);
```

- Classes become `IDisposable` `public sealed class`es. `Dispose` releases the reference.
- If `Dispose` is forgotten, a finalizer releases the reference (they use `SafeHandle`).
- Using a disposed reference throws `ObjectDisposedException`. Compare identity with `SameObject`.

For classes in Swift, Ruby and Kotlin, see each language's section under [Using the bindings](#using-the-bindings).

#### Class methods

A class's `def self.xxx` becomes an associated function in Rust (`TodoList::make(...)`) and a static method in C# (`TodoList.Make(...)`). The C function name is `spb_<lib>_<class>_s_<method>`. Inherited class methods are generated for child classes too. Calling one through a child class calls it on the child class in Ruby as well, so calling `def self.create(n) = new(n)` through `Dog` creates a `Dog` (the return type follows the annotation; in C# the object comes back as its actual class). Class methods cannot be listed in `entries` (those of the classes in `classes` are published automatically).

#### Inheritance

List a parent class and its child classes in `classes` and the host can use the relationship as well. Overridden methods dispatch to the child's implementation in Ruby, even when called through the parent type.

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
let dog = Dog::new("rex")?;           // takes Animal's initialize arguments
dog.speak()?;                          // Animal's methods through Deref ("Woof")
zoo::hear(&dog)?;                      // &Dog can be passed for an &Animal argument
let a: Animal = zoo::any(0)?;          // returned as the parent type
if a.is::<Dog>() {
    let d: Dog = a.downcast::<Dog>().unwrap();   // gives back the original value as Err if it is not a Dog
}
let up: Animal = dog.clone().into();   // upcast
```

```csharp
using var dog = new Dog("rex");
Zoo.Hear(dog);                         // Dog inherits from Animal
using var a = Zoo.Any(0);              // comes back as an object of its actual class (Dog)
if (a is Dog d) d.Fetch();
```

- Rust: a child class implements `Deref<Target = parent>`, and `AsRef` / `Borrow` / `From` for every ancestor. Pass it to a nilable argument (`Option<&Animal>`) as `Some(dog.as_ref())`.
- C#: a child class inherits from its parent, and only classes without descendants are `sealed`. Wherever objects are returned (including array elements and Hash values), an object of the published class closest to the actual class is created.
- Methods published on a parent class are not generated again on child classes (they are used from the parent through inheritance or `Deref`). If the parent class is not in `classes`, inherited methods are generated directly on the child class.
- Arrays (`Array[Animal]`) and Hashes (`Hash[String, Animal]`) of a parent class can be passed and received with instances of child classes mixed in (in C#, the elements are also objects of their actual classes).

#### What cannot be published

The following are reported, per method and with a reason, as errors or warnings.

| Target | Result |
|---|---|
| A public method without an RBS annotation | Error (make it `private` or annotate it) |
| A class that Spinel made a value type (a struct passed by value) | Error (Spinel can make small immutable classes value types) |
| An argument or return value of a class not in `classes` | Error (suggests adding it to `classes`) |
| A method that takes a block whose type is not in the annotation | Skipped with a warning (see [Blocks](#blocks)) |
| Methods made by `attr_*`, operators (`==`, `+` and so on), setters (`name=`) | Skipped with a warning (not supported) |
| Methods with optional or variable-length arguments | Error |
| A public class method (`def self.xxx`) without an RBS annotation | Error (make it `private_class_method` or annotate it) |
| A class method and an instance method with the same name in the same class (`self.size` and `size`) | Error (they get the same name in Rust and C#) |

### Blocks

A block that is used up within the call (one that is finished before the method returns, as with `each`) can be passed as a closure (Rust) or a delegate (C#). Write the block's type in the annotation with the standard RBS syntax. Both `yield` and `&block` with `call` work.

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

- **Types**: Block arguments can be `Integer` / `Float` / `bool` / `String` / classes in `classes`, and the return value `void` / `Integer` / `Float` / `bool` / `String`. Nilable types are not supported. The block cannot be optional (`?{ ... }` is not supported).
- **Rust**: The block is the last argument of the crate's function, of type `FnMut(<args>) -> Result<<return>>`. It needs neither `Send` nor `'static`, so it can borrow outer variables with `&mut` or capture an `Rc`. Strings come as `&str` and objects as `&Item` (borrowed for the call; `clone` it to keep it).
- **C#**: The block is the method's last argument, of type `Action<...>` or `Func<..., R>`. Objects come as an `Item` that holds one reference, so it can be kept as is (`Dispose` it when done).
- **Exceptions**: When the closure returns `Err` or the delegate throws, a Ruby exception is raised where the block was called. If Ruby does not rescue it, the whole call fails.
  - Rust: the `Err`'s `class` and `message` become the Ruby exception's class name and message, and come back as the call's `Err`. Inside the closure, an `Err` from a call into the core can be returned with `?`.
  - C#: when the call fails, the exception the delegate threw is rethrown as is (an `ArgumentException` stays an `ArgumentException`). The Ruby exception's class name is the `ClassName` for a `SpinelException`, otherwise `RuntimeError`.
  - A panic inside a Rust closure is stopped before the C boundary and resumed after the call returns.
- **Reentrancy**: The block can call functions of the same core (and pass blocks to them).
- **Threads**: The block runs on the thread that made the call, also in cores that use threads. The dispatch thread asks the calling thread to run the block and waits outside the GC until it finishes.
  - Starting another thread inside the block that calls into the core, and waiting for it, deadlocks (the outer call has not finished).
- **Blocks cannot be stored**: The core cannot store a block as a Proc (in an instance variable, for example) and call it after the method returns (the host's closure is gone once the call ends). For things called later, use the form in [Stored Procs](#stored-procs).

### Stored Procs

Anything the core stores (in an instance variable, for example) and calls after the method returns, such as an event handler, is annotated as a Proc-typed argument (`^(args) -> return`) instead of a block. The host passes it as a closure (Rust) or a delegate (C#).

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

- **Types**: A Proc's arguments and return value can use the same types as blocks. Proc-typed arguments can appear any number of times in module functions, class methods, instance methods and `new` (`initialize`). Procs that take a block (`^(T) { ... } -> U`) are not supported.
- **Nilable**: Writing `(^(T) -> U)?` lets the host pass nil. In Rust it is `Option<Box<dyn Fn(...) -> Result<...> + Send + Sync>>` (`None` needs no type annotation; pass `Some(Box::new(|x| ...))`), and in C# `Action<...>?` / `Func<...>?`.
- **Rust**: The type is `Fn(<args>) -> Result<<return>> + Send + Sync + 'static`, because it may be called later from any thread, and concurrently. Use `Mutex` or `Atomic*` to change state. A panic inside the closure becomes a Ruby `RuntimeError` (there is no place to resume it after the call).
- **C#**: The type is `Action<...>` or `Func<..., R>`. An exception the delegate throws becomes a Ruby exception (the class name is the `ClassName` for a `SpinelException`, otherwise `RuntimeError`, with the message "type name: message").
- **Exceptions**: A Ruby exception is raised where the Proc was called. If Ruby does not rescue it, the call running at that time (`emit`, for example) fails.
- **Reentrancy**: The Proc can call functions of the same core.
- **Threads**: A Proc called during a host call runs on the calling thread, like a block. A Proc called from a `Thread` of a core that uses threads runs on that Thread (an OS thread that is none of the host's threads). The GC is not stopped meanwhile.
  - Calling into the core from inside the Proc runs as an ordinary call. But if a host call is waiting for that Thread to finish, it deadlocks (the outer call has not finished).
- **Lifetime**: When the core lets go of the Proc and the GC collects it, the host's closure is dropped (Rust) and the reference to the delegate is removed (C#). When that happens depends on Spinel's GC. Procs still stored when the process exits are not released (the host is already shutting down).

#### Methods that return Procs

Make the return type a Proc type (`#: (Integer) -> ^(Integer) -> Integer`) and the host can call the Proc that the core created.

```ruby
module Maker
  #: (Integer) -> ^(Integer) -> Integer
  def self.adder(n) = ->(x) { x + n }
end
```

```rust
let add5 = maker::adder(5)?;        // crate::MakerAdderProc
println!("{}", add5.call(10)?);     // 15; released on drop
```

```csharp
using var add5 = Maker.Adder(5);    // MakerAdderProc
Console.WriteLine(add5.Invoke(10)); // 15; released by Dispose
```

- **Type**: The returned Proc is wrapped in a type named `<module or class><method name>Proc` (`<class>S<method name>Proc` for class methods). Call it with `call` in Rust (`&self`; it is `Send` / `Sync`, so it can be sent to another thread) and `Invoke` in C#. The Proc's arguments and return value can use the same types as ordinary methods (arrays and objects too). With `(^(T) -> U)?`, nil is `None` in Rust and `null` in C#.
- **Lifetime**: Until the host releases it (drop in Rust; Dispose or the GC finalizer in C#), the core's GC does not collect the Proc. Values the Proc captured (`self`, if an instance method returned it) stay alive too. Calling `Invoke` after Dispose in C# throws `ObjectDisposedException`.
- **Procs passed by the host**: If the core returns a closure that the host passed as a Proc-typed argument, calling it runs the host's closure.

### Cores that use threads

When the core uses `Thread`, `Mutex`, `Queue` and so on, spinel builds it with the thread-aware runtime (`--print-build` shows `-DSP_THREADS`). spinbind detects this and switches the shim to the following scheme. No configuration is needed.

- The shim starts one dedicated thread (the dispatch thread) and runs the initialization and every call on it. Host threads only hand over the request and wait for it to finish, so calls can come from any thread.
- While waiting for requests, the dispatch thread is "outside" from the point of view of Spinel's GC. When a core Thread triggers a GC, it proceeds without waiting for the host.
- Core Threads keep running after the call returns. Starting a long-lived Thread at the top level is fine.
- Calls still run one at a time. Make long-running work start a Thread in the core and return right away, or use `concurrent` below (waiting for a long time inside a call stops other calls meanwhile).
- Core Threads and host calls can access the same object at the same time. Use Ruby's `Mutex` for mutual exclusion.
- Each call costs the thread hand-off on top of a core without threads (less than 1 µs; about 0.7 µs per call in local measurements).

Building needs `lib/libspinel_rt_mt_pic.a`, which Spinel's `make runtime-pic` builds. Windows DLLs can be built too (the Windows runtime, including the threaded one, is built automatically). For notes on unloading the library, fork and process exit, see [Notes on cores that use threads](#notes-on-cores-that-use-threads).

#### Running calls concurrently (`concurrent`)

```toml
[spinbind]
concurrent = true   # or the maximum number of Threads (2 to 1024; true means 64)
```

Normally, host calls are queued one at a time. When the core waits for I/O (HTTP, a database, `sleep` and so on), calls from other threads wait too. With `concurrent`, calls run on a pool of Spinel Threads inside the core, so calls from different threads proceed concurrently. Spinel's Threads run without a GVL, so computation also runs on several CPUs at once.

- Good fits: servers that handle requests on several threads, such as Puma; GUI apps (reading from the core on the UI thread while a long sync runs in the background); work split across several threads that each call into the core.
- **Write the core expecting to be called concurrently.** Calls run at the same time, so anything that changes module or object state must be protected by a `Mutex` (with Spinel, changing an Array or a Hash from several Threads at once without protection can crash the process). Without `concurrent`, calls run one at a time as before.
- The core automatically becomes a core that uses threads (the same constraints apply; the core itself does not need to use Thread).
- The pool starts with 2 Threads and grows up to the maximum as concurrent calls increase. A Thread that gets no requests for about 50 ms ends, back down to 2. Calls beyond the maximum wait until a Thread is free.
- Blocks still run on the calling thread. They can call into the core (another Thread runs that call). Stored Procs also run on the calling thread when called during a call, and where they are when called from a core Thread.
- Back-to-back calls from one thread take about as long as without `concurrent` (around 1 µs in local measurements). Right after concurrent calls increase, calls are slightly slower (a few µs) until the extra Threads wind down.

### Async calls

For Swift and C#, an async version is also generated for each function and method that does not take a block. It calls the synchronous version on a background thread and waits. Use it in GUI apps to keep long calls off the UI thread.

```swift
// Swift: an async throws version with the same name (macOS 10.15 / iOS 13 or later)
let n = try await Hoge.add(a: 40, b: 2)
async let a = Conc.work(ms: 300)       // wait for both at once
async let b = Conc.work(ms: 300)
let (x, y) = try await (a, b)
```

```csharp
// C#: XxxAsync returning a Task
long n = await Hoge.AddAsync(40, 2);
long[] ws = await Task.WhenAll(Conc.WorkAsync(300), Conc.WorkAsync(300));
```

- Calls only run concurrently in a [`concurrent`](#running-calls-concurrently-concurrent) core. In other cores, async calls are still queued one at a time (they still keep the UI thread free).
- Methods that take a block, and constructors (`new`), have no async version. Blocks are promised to run on the calling thread, which does not fit an async version that runs on a background thread. Call the synchronous version from a background thread if needed.
- Swift: the async version has the same name as the synchronous one, so in an async context (inside an async function, SwiftUI's `.task` and so on) the async version is chosen and needs `try await` (it is a compile error without it). To call synchronously from an async context, call it from inside a synchronous function.
- C#: when the async name (`AddAsync`, for example) collides with another method of the core (`add_async`, for example), that async version is not generated and a warning is printed. It uses `Task.Run` (the thread pool).
- Rust gets no async versions. With tokio and the like, wrap calls in `tokio::task::spawn_blocking(|| hoge_core::hoge::add(40, 2))` (so the bindings do not depend on a particular async runtime).
- Ruby gets no async versions. Calls release the GVL, so wrapping them in `Thread.new { ... }` waits concurrently.
- Kotlin gets no async versions (wrap calls from coroutines in `withContext(Dispatchers.IO)` or the like).

### Generated files

```
bindings/
  native/
    <lib>.h                   the flat C ABI header (shared by all platforms)
    linux-x64/
      lib<lib>.so             shared library (for loading at run time, as C# does)
      lib<lib>.a              static library (for Rust; includes the runtime)
      <lib>.libs              extra libraries needed for static linking ("-lm" and so on)
    win-x64/
      <lib>.dll               Windows DLL
      lib<lib>.dll.a          the DLL's import library (for linking with mingw)
    osx-arm64/
      lib<lib>.dylib          shared library (install_name is @rpath/lib<lib>.dylib)
      lib<lib>.a              static library (for Rust / Swift; includes the runtime)
      <lib>.libs
    ios-arm64/                for iOS devices (iossimulator-arm64/ is for the simulator)
      lib<lib>.a              static library (includes the runtime; goes into the xcframework)
      <lib>.libs
    android-arm64/            for Android arm64-v8a (android-x64/ is for x86_64, mainly the emulator)
      lib<lib>.so             shared library (includes the runtime; goes in the app's jniLibs/<ABI>/)
  rust/
    Cargo.toml  build.rs  src/lib.rs
  csharp/
    <namespace>.csproj  Native.g.cs  <Module>.g.cs  <Class>.g.cs
  swift/<module>/
    Package.swift
    Sources/C<module>/        module.modulemap and <lib>.h (imports the C header into Swift; for Linux)
    C<module>.xcframework/    static libraries, headers and module maps for macOS, iOS and the iOS Simulator (only when generated on macOS)
    C<module>.libs            system libraries that the xcframework's static libraries need
    Sources/<module>/         Runtime.swift  <Module>.swift  <Class>.swift  Procs.swift
  ruby/
    <gem>.gemspec
    lib/<gem>.rb              the file to require
    lib/<gem>/                runtime.rb (loads the native library and declares ffi functions)  <module>.rb  <class>.rb  procs.rb
  kotlin/
    src/<package>/            Runtime.kt  <Module>.kt  <Class>.kt
    jniLibs/<ABI>/            lib<lib>.so for Android (arm64-v8a / x86_64; only when android is built)
```

Intermediate files go in `core/build/spinbind/` and are removed by `spin clean`. They are the C that spinel produced, the shim's C, the C of the Kotlin JNI glue, object files, and the facade generated for classes (`spinbind_facade.rb`).

### Using the bindings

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
        Err(e) => println!("{}: {}", e.class, e.message),   // a Ruby raise
        Ok(_) => {}
    }
    Ok(())
}
```

- Each Ruby module becomes a Rust module (`Hoge` is `hoge_core::hoge`).
- `foo?` becomes `is_foo` and `foo!` becomes `foo_bang`. Rust keywords get `r#`.
- Return values are `hoge_core::Result<T>` (`Error { class, message }`).
- On Linux and macOS the static library is linked, so no `.so` / `.dylib` is needed at run time. The native library's location can be overridden with the environment variable `SPINBIND_<LIB>_NATIVE_DIR` (the `<rid>` directory itself).
- On Windows, both targets use the same DLL. The build copies the DLL into `target/<profile>` (and `deps/` and `examples/`), so `cargo run` and `cargo test` work as is. When distributing, put `<lib>.dll` next to the exe.

  | Built on | Target | Requirements |
  |---|---|---|
  | Windows | `x86_64-pc-windows-msvc` (rustup's default) | Nothing extra (the DLL is referenced through `raw-dylib`) |
  | Linux / WSL (cross-build) | `x86_64-pc-windows-gnu` | mingw-w64 (as the linker; links against the bundled `lib<lib>.dll.a`) |
  | Windows | `x86_64-pc-windows-gnu` | mingw-w64 from MSYS2 or similar (the linker `x86_64-w64-mingw32-gcc`) |

- Nilable String arrays and Hash arguments are taken as `Option<&dyn ...>`.
  ```rust
  // from test/e2e/kinds_core
  kinds::hsum_opt(None)?;                     // no type annotation needed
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

- Each Ruby module becomes a `public static class`, with method names in PascalCase (`find_index` is `FindIndex`, `positive?` is `IsPositive`).
- `raise` is thrown as a `SpinelException` (`ClassName`, `RubyMessage`).
- Passing null for a non-nullable argument throws `ArgumentNullException`.
- The native library for the running OS and CPU (`<lib>.dll` / `lib<lib>.so` / `lib<lib>.dylib`) is copied into the output directory of the referencing app automatically. It is loaded only from the directory of the bindings assembly (so that, on Windows, another DLL with the same name on `PATH` or in the current directory is never loaded).
- If the namespace has a part with the same name as a module (`Hoge.Core` and `Hoge`, for example), `Hoge.Add` resolves to the namespace in the app. spinbind warns about this.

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

- Each Ruby module becomes a `public enum` with `static func`s. Function names and argument labels are camelCase (`find_index` is `findIndex`, `positive?` is `isPositive`, `save!` is `saveBang`), and the argument labels are the Ruby argument names.
- `raise` is thrown as a `SpinelError` (`className`, `message`). Every function `throws`.
- Classes are Swift classes. When the last reference goes away (`deinit`), the object can be collected by Ruby's GC. `sameObject(_:)` tells whether two refer to the same Ruby object. Ruby inheritance becomes Swift class inheritance, and objects returned as a parent type are objects of their actual class, so `as?` / `is` work. Class methods are `class func`s.
- Blocks are non-escaping closures (`(Int) throws -> Void` and so on). An error thrown by the closure becomes a Ruby exception, and when the call fails, the original error is rethrown. Stored Procs are `@escaping @Sendable` closures, and methods that return Procs return a class that can be called like a function (`callAsFunction`).
- Objects and the classes that wrap returned Procs are `Sendable` (calls are serialized inside the library).
- The native library is linked statically.
  - macOS and iOS: on macOS, spinbind builds `bindings/swift/<module>/C<module>.xcframework` (static libraries, headers and module maps for whichever of macOS, iOS devices and the iOS Simulator are in `platforms`), and `Package.swift` uses it as a `binaryTarget`. No `unsafeFlags` are used, so the package also works as a git URL dependency and when added to an Xcode project (File > Add Package Dependencies). Building the xcframework needs Xcode (`xcodebuild`).
  - Linux (and macOS without the xcframework): `Package.swift` links `bindings/native/<rid>/lib<lib>.a` through `unsafeFlags`. SwiftPM only allows packages with `unsafeFlags` as path dependencies (`.package(path:)`), so they cannot be used through a git URL.
- To distribute through a git URL, put `bindings/swift/<module>/` (including the xcframework) at the root of the repository (SwiftPM requires `Package.swift` at the repository root). Distributing the xcframework as a zip in a release (`url:` and `checksum:`) is planned.
- Works on Linux (x64 / arm64), macOS (arm64 / x64) and iOS (devices and the simulator; arm64). For macOS add `"macos"` to `platforms`, for iOS add `"ios"`, and generate on macOS.
- iOS requires the xcframework (`Package.swift` is evaluated on macOS even when building for iOS, so linking `bindings/native` directly does not work). With `"ios"` in `platforms`, the minimum iOS version in `Package.swift` is 13.0. The app (and its Package.swift `platforms`) must target iOS 13.0 or later too.
- If the Swift module name is the same as a module or class name (the default `Kinds` and a `Kinds` module, for example), `Kinds.Xxx` in the app cannot refer to the module. spinbind warns about this.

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

- The API has the same shape as the original Ruby. Under the `[spinbind.ruby] module` namespace there are modules and classes with the same names, and method names (including `valid?` and `save!`) and argument order are unchanged.
- Calls go through the [ffi gem](https://github.com/ffi/ffi) to the shared library in `bindings/native/<rid>/` (`lib<lib>.so` / `lib<lib>.dylib` / `<lib>.dll`). Neither a C compiler nor Spinel is needed. The location can be changed with the environment variable `SPINBIND_<LIB>_NATIVE_DIR` (the rid directory). The gem does not include the native library, so for now use it as a path dependency.
- Calls release the GVL (ffi's `blocking: true`), so other Ruby threads keep running. Calls into the core themselves are still queued one at a time, as in the other languages. If the core waits for I/O, make it [`concurrent`](#running-calls-concurrently-concurrent) (when calling from several threads, as in Puma).
- When using `preload_app!` in Puma's cluster mode, do not call a core that uses threads (including `concurrent` cores) in the parent process. It can no longer be called from forked children (see [Notes on cores that use threads](#notes-on-cores-that-use-threads)).
- Core exceptions of built-in exception classes (`ArgumentError`, `KeyError`, `Errno::ENOENT` and so on) are raised as those classes. Others, such as exception classes defined in the core, become `<module>::SpinelError` (with the original class name in `class_name`).
- Wrong argument types raise `TypeError`, and Integers that do not fit in 64 bits raise `RangeError`. `bool` arguments follow Ruby truthiness (`nil` is false). Strings are converted to UTF-8 when passed (UTF-8, US-ASCII and ASCII-8BIT strings are passed as is), and returned Strings are UTF-8. Bytes that are not valid UTF-8 are returned as is rather than raising (`valid_encoding?` is false).
- Classes are Ruby classes, with Ruby inheritance kept as is. Objects returned as a parent type are objects of their actual class. When no references remain (after GC), the core object can be collected too. Wrappers of the same core object are `==` / `eql?` and have the same `hash` (they are different wrapper objects, so `equal?` is false). Classes that do not publish `new` have a private `new`.
- Blocks are ordinary blocks. `break`, `next`, `throw` and exceptions mean the same as in Ruby. Only `return` out of the method that contains the block is not supported (`LocalJumpError`). Stored Proc arguments accept anything that responds to `call` (a Proc, a lambda, a `Method` and so on). Methods that return Procs return an object callable with `call` (also `[]` and `to_proc`).
- Blocks and Procs run in a separate Fiber so that `break` and exceptions never jump over C frames. The caller Fiber's fiber-local values (`Thread.current[:x]`) and Fiber storage (`Fiber[:x]`) are copied in before running and copied back afterwards (even when it ends with an exception), so the block sees the same state as if it ran in the caller's Fiber (the copying adds a little time per block call as values grow; about 1 µs → 3 µs with three values and storage). Procs called from core Threads run on the ffi gem's callback thread.
- Checked on Linux and macOS. The Windows DLL should load the same way but has not been checked. iOS is not supported.

#### Kotlin (alpha)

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

- Ruby modules become `object`s, classes become `class`es, and class methods become functions of the `companion object` (all with `@JvmStatic`). Method and argument names are camelCase (`valid?` is `isValid`, `save!` is `saveBang`). Exceptions are `SpinelException` (`className` and `message`), and a returned string that is not valid UTF-8 raises `EncodingError`.
- Calls use JNI. spinbind generates the JNI glue (C) and links it into the native library (`lib<lib>.so` / `lib<lib>.dylib`). The Kotlin side calls `System.loadLibrary("<lib>")` on the first call. The glue goes only into the Linux, macOS and Android libraries, not the Windows and iOS ones.
- Objects release their core reference when they are collected by the GC (`java.lang.ref.Cleaner`). They are `AutoCloseable`, so `close()` or `use { }` can release them earlier. Using one after it is released throws `IllegalStateException` (do not `close()` an object that another thread is calling). `sameObject` tells whether two refer to the same Ruby object. Ruby inheritance becomes Kotlin class inheritance, and objects returned as a parent type are objects of their actual class (`is` / `as` work).
- **Blocks** are Kotlin lambdas as the last argument (function types such as `(Long) -> Unit`). They are called on the calling thread, only during the call. They may change outer variables directly and call into the core (with nested blocks too). Whatever the lambda throws becomes a Ruby exception (the class of a `SpinelException`, otherwise `RuntimeError`), and when the call fails, the original is rethrown.

  ```kotlin
  var sum = 0L
  Blk.eachN(4) { i -> sum += i }
  bag.countIf(2) { name, k -> name.length + k > 6 }
  ```

- **Stored Proc** arguments are Kotlin function types too (`((Long) -> Unit)?` if nilable). The core stores them and calls them during later calls or from core Threads. When the core lets go of the Proc, the reference to the lambda is removed. When called from a core Thread (not a JVM thread), the call runs on a JVM thread provided by the glue (`spinbind-jni`), and the core Thread waits meanwhile.
- **Methods that return Procs** return an `<Owner><Method>Proc` class (`MakerAdderProc`, for example). It can be called like a function (`add5(10)`; `operator fun invoke`), and is released by the GC or by `close()`.
- **JVM (Linux and macOS)**: add `bindings/kotlin/src` to the sources and tell the JVM where the native library is, as in `java -Djava.library.path=bindings/native/<rid>`.
- **Android**: with `"android"` in `platforms`, `bindings/kotlin/jniLibs/<ABI>/lib<lib>.so` is generated too. Add the sources and jniLibs in the app module's `build.gradle.kts`.

  ```kotlin
  android {
      defaultConfig { minSdk = 34 }
      sourceSets["main"].kotlin.srcDir("../../bindings/kotlin/src")
      sourceSets["main"].jniLibs.srcDir("../../bindings/kotlin/jniLibs")
  }
  ```

- Checked by running the e2e apps on the Linux JVM and on an Android emulator (API 34, x86_64; in CI) (`scripts/e2e.sh kotlin` and `android-run`). Not checked inside an Android app (APK) or on real devices.

#### C (for other languages)

Every function in `bindings/native/<lib>.h` has this shape:

```c
/* Returns 0 on success, 1 on an exception (details in spb_err) */
int32_t spb_<lib>_<module>_<method>(<arguments...>, <outputs...>, spb_error *spb_err);
```

- **Arguments**: Strings are passed as `(const uint8_t *, size_t)`, arrays as `(ptr, len)`, and String arrays as `(ptrs, lens, len)`. Hashes are passed as a key array, a value array and the element count. Nilable arguments get an extra trailing `uint8_t <name>_nil`.
- **Return values**: Written to the output argument `spb_out` (`spb_out_keys` and `spb_out_vals` for Hashes). Nilable return values get `spb_out_nil`.
- **Freeing**: Free the `ptr` of a received `spb_bytes` / `spb_list` with `spb_<lib>_free`. A String array is freed with a single call. Free exception details with `spb_<lib>_error_free`.
- **Objects**: Passed as `void *` handles (nil is `NULL`). Function names are `spb_<lib>_<class>_new` and `spb_<lib>_<class>_<method>`, and the first argument of an instance method is the receiver. A handle received as a return value holds one reference, so release it with `spb_<lib>_release` when done. To duplicate one, add a reference with `spb_<lib>_retain`. Arrays of objects are passed as a handle array and a count (`void *const *`, `size_t`) and received as an `spb_list` (an array of `void *`). Release each received handle with `spb_<lib>_release` and free the array itself with `spb_<lib>_free`. Hashes whose values are objects work the same way, with an array of handles as the values. Passing a released handle raises `ArgumentError`. Handle classes are checked too, so passing a handle of another class raises `TypeError` (`Item expected but got TodoList`, for example). Handles of child classes can be passed for arguments of the parent class's type. `spb_<lib>_class_of` gives a handle's actual class (the number of the closest published class; the numbers are `spb_<lib>_class_<Cls>` in the header), and `spb_<lib>_is_a(handle, cls)` checks ancestry. However, if a released object is collected by the GC and its address is reused for another object, an old handle points to that other object. Do not use released handles (the Rust and C# bindings prevent this through their types).
- **Threads**: Calls are serialized inside the library, so they can come from any thread. Initialization (running the core's top level) happens automatically on the first call.
- **Cores that use threads**: Calls look the same when the core uses `Thread` / `Mutex` / `Queue` and so on (see [Cores that use threads](#cores-that-use-threads)).
- **Procs (stored and called later)**: A Proc-typed argument is passed as three values: a function pointer (`spb_<lib>_<module>_<method>_<name>_proc`, with the same shape as a block function), `void *<name>_ctx` and `spb_release_fn <name>_release` (`void (*)(void *ctx)`). `<name>_release(<name>_ctx)` is called exactly once, after the core lets go of the Proc (when the GC collects it) or when the call fails before handing over the Proc. Which thread calls it is not specified. It is not called while the process is exiting. To pass nil for a nilable Proc, make all three `NULL`.
- **Functions that return Procs**: The return value is the number of the returned Proc (`int64_t`; 0 for nil). Call it with `spb_<lib>_<module>_<method>_proc_call(number, <arguments...>, <outputs...>, spb_err)` and release it with `spb_<lib>_<module>_<method>_proc_drop(number, spb_err)` when done. Calling a released number raises `NoMethodError`.
- **Blocks**: A function that takes a block takes `spb_<lib>_<module>_<method>_block spb_blk, void *spb_blk_ctx` before the outputs. A block function has the shape `int32_t (*)(void *ctx, <arguments...>, <output>, spb_error *err)` and returns 0 on success and 1 on an exception. Argument types are `int64_t` / `double` / `uint8_t` / `(const uint8_t *, size_t)` / `void *` (an object; a handle borrowed for the call, so `spb_<lib>_retain` it to keep it). The output (the block's return value) is `int64_t *` / `double *` / `uint8_t *` / `spb_bytes *`. Allocate string return values and an exception's `cls` / `msg` with `spb_<lib>_alloc` (the shim copies and frees them). The exception is raised as a Ruby exception, and if Ruby does not rescue it, the whole call fails with an exception of the same class and message.

## Architecture

spinbind wraps the C that Spinel produces for libraries in a flat C ABI that other languages can call safely, and generates the bindings for each language on top of it.

```
core/*.rb + spin.toml [spinbind]
   │
   │ 1. Read the configuration (spinbind/config.rb, toml.rb)
   ▼
Facade (build/spinbind/spinbind_facade.rb)              ← only with classes or blocks
   │ 2. Find the classes' public methods with spinel --ext-class, and wrap
   │    new and instance methods in typed module functions (facade.rb)
   ▼
spinel -c --ext-entry ... --print-build                 → <lib>_core.c, the contract header <lib>_core.h, build inputs
spinel --emit-types --ext-entry ...                     → method locations and inferred types (JSON)
   │ 3. Match the contract header (C types), --emit-types (locations) and the inline RBS
   │    right before each definition (Ruby types) into an intermediate representation (IR)
   │    (contract.rb, emit_types.rb, rbs.rb, types.rb, ir.rb)
   │    Name collisions are all checked before generating (name_check.rb)
   ▼
IR ──┬─ shim (the flat C ABI; generator/shim.rb) + the Kotlin JNI glue (generator/kotlin.rb)
     │     │ 4. Build them with the Spinel runtime for each platform (native.rb, platform/*.rb)
     │     ▼
     │   bindings/native/<rid>/ (.so / .a / .dll / .dylib) and <lib>.h
     │
     └─ 5. The bindings for each language (generator/rust.rb, csharp.rb, swift.rb, ruby.rb, kotlin.rb)
           → bindings/rust, csharp, swift, ruby, kotlin
```

### Components

| Component | Role |
|---|---|
| Facade | `spinel --ext-entry` can only publish a module's `def self.xxx`. To publish a class's `new` and instance methods, and methods that take blocks, spinbind generates Ruby that wraps them in typed module functions and uses it as spinel's entry |
| Contract header and IR | The C types in the contract header that spinel produces (declarations such as `sp_int sp_Hoge_s_add(sp_int lv_a, sp_int lv_b);`) are matched against the Ruby types in the inline RBS. Mismatches and unsupported types are errors naming the method. Neither the contract header nor `--emit-types` tells whether a value is nilable, so the inline RBS is authoritative. Every generator looks only at the IR |
| shim | Exposes only C primitive types, pointers and lengths to the host. Spinel runtime types (`sp_String` and so on), the GC and exceptions (setjmp / longjmp) are all handled inside the shim |
| Language generators | Wrap the shim's C ABI in APIs that follow each language's conventions (Rust's `Result`, C#'s exceptions and `IDisposable`, Swift's `throws`, Ruby's original shape, Kotlin's `AutoCloseable`). Rust, C#, Swift and Ruby call the shim directly through their FFI (Rust's `extern "C"`, C#'s P/Invoke, a Swift C module, Ruby's ffi gem). Only Kotlin links JNI glue (C) generated by spinbind into the native library |
| Platforms | OS differences such as file extensions, link flags and control of exported symbols are kept in `spinbind/platform/*.rb` |

### How it works at run time

- **Serialized calls**: The shim runs calls one at a time under a global mutex (with `concurrent`, on a pool of Spinel Threads), so the host can call from any thread.
- **Initialization**: The core's top level runs once, on the first call. If it raises, every later call returns that exception.
- **Passing values**: Arguments are built into Spinel values inside the shim and registered as GC roots during the call. Return values are copied from the GC heap into `malloc`ed memory (the host frees them with `spb_<lib>_free`). Objects are passed as reference-counted handles and kept as GC roots while the host holds them.
- **Exceptions**: A Spinel raise is stopped inside the shim and turned into an `spb_error` (class name and message). Each language's bindings turn that into the language's exception or error value.
- **Cores that use threads**: The dispatch thread runs every call, and host threads never touch Spinel (see [Cores that use threads](#cores-that-use-threads)).
- **Exported symbols**: Native libraries export only `spb_<lib>_*` (plus JNI's `Java_*` in Kotlin shared libraries). The Spinel runtime's symbols are hidden inside the library.

### Cross-building the runtime

For platforms other than Linux, spinbind rebuilds Spinel's runtime from the Spinel source (cross-building with mingw-w64 for Windows, Xcode's clang for iOS and the NDK's clang for Android; for macOS it rebuilds with `-fno-common`).

- The Spinel source is built from a snapshot that includes uncommitted changes in the working tree (`git stash create`), extracted into a work directory. The working tree is never touched.
- The result is cached in `~/.cache/spinbind/spinel-<kind>/` (first time only; about a minute for Windows). It is rebuilt when the Spinel revision changes, and the three newest caches are kept.
- spinbind processes running at the same time take a lock and build one at a time.
- On Windows, Spinel's exceptions (implemented with setjmp / longjmp) use neither the CRT's version nor the compiler's built-ins, but a small implementation that spinbind puts into the DLL. The UCRT's longjmp kills processes that have CFG (Control Flow Guard) enabled, such as .NET, when it longjmps into a mingw-built DLL, treating it as invalid. And clang 18's built-in saves the frame pointer of some functions incorrectly on Windows x64.

## Caveats

### Limitations

- Only top-level modules' `def self.xxx` and top-level classes can be published (`A::B.m` is not supported by spinel's `--ext-entry`).
- Methods with optional, variable-length or keyword arguments cannot be published.
- Procs that take a block (`^(T) { ... } -> U`) can be neither arguments nor return values.
- spinel refuses to compile methods that destructively modify their arguments (values are passed as copies, so changes would never reach the caller).
- Cores that depend on a spin package bundling C (`[package] sources`) cannot be built (spinbind stops, naming the package and file). spin compiles a package's C only for executables, so there is no position-independent code (`-fPIC`) for shared libraries and no objects for Windows. Switch to a package without C, or use that C library (SDL and so on) directly from the host (Rust / C#). Packages bundled with Spinel (json and so on) work for Linux (`make runtime-pic` builds position-independent versions).
- Native libraries for macOS can only be built on macOS (no cross-building from Linux).
- Native libraries for Windows can only be built on Linux (including WSL).

### Notes on cores that use threads

- Once loaded, the library is never unloaded (`-z nodelete` on Linux; the DLL is pinned on Windows). There is no way to stop the dispatch thread and core Threads, so `dlclose` / `FreeLibrary` do nothing.
- Forked child processes cannot call it (Linux). The child has no dispatch thread, so calls return `ThreadError`. If it was never called before the fork, the child can use it.
- When the process exits, core Threads end with it (as when a Ruby program ends). Avoid calling from other threads while the process is exiting.

### Mobile (alpha)

iOS and Android are at the stage where only building and some checks are done. What is generated and how it is used may change.

| | Produces | Languages | What is checked |
|---|---|---|---|
| iOS | Static libraries for devices and the simulator (arm64) | Swift, C | The C and Swift apps run on GitHub Actions' iOS Simulator. Devices: linking only |
| Android | Shared libraries for arm64-v8a and x86_64 (with the Kotlin JNI glue) | Kotlin (alpha), C | The C and Kotlin apps run on GitHub Actions' Android emulator (API 34, x86_64; Kotlin through `app_process`, not as an APK). arm64-v8a: linking only. Not checked on real devices |

iOS notes:

- Static libraries only, for Swift and C (Rust and C# are not generated for iOS).
- The simulator build covers only simulators on Apple Silicon Macs (arm64), not simulators on Intel Macs (x86_64). Running on a simulator selected in Xcode (Debug) works, but builds that include x86_64 (`xcodebuild -destination 'generic/platform=iOS Simulator'`, or Release builds for the simulator) fail to link. In that case, set `EXCLUDED_ARCHS[sdk=iphonesimulator*] = x86_64` in the app's build settings.
- iOS apps run in a sandbox, so anything in the core that starts another process (`system`, backticks, `fork` and so on) fails.

Android notes:

- **The minimum API level is 34 (Android 14).** Spinel's runtime uses functions (`__freadahead` and others) that earlier Android libc (bionic) lacks.
- Shared libraries are linked so that they load on devices with a 16 KB page size (a Google Play requirement).
- `String#crypt` is not available (bionic has no `crypt`). Using it fails to link.
- As with iOS, cores that use the C of a package bundled with Spinel (json and so on) cannot be built.
- Android apps run in a sandbox too, so anything in the core that starts another process may fail.

## Developer guide

```sh
# Unit tests (spin test; expected output in test/*.rb.expected)
spin test

# End-to-end tests: generate from examples/core and test/e2e/*_core and compare the output of
# the C (.so / .a / dlopen / Windows DLL), Rust, C#, Swift, Ruby and Kotlin apps with the expected output
SPINEL_PATH=~/src/github.com/waka/spinel scripts/e2e.sh

# Run only the given stages (all but gen use bindings that were already generated)
scripts/e2e.sh gen swift

# Copy the C# apps and DLLs to Windows for manual checks
scripts/export-windows-check.sh /mnt/c/Users/<name>/spinbind-check
```

With no stages, `scripts/e2e.sh` runs everything: `gen` (generate every core; builds spinbind once and runs it in each core's directory) and `c` in order, then the rest in parallel: `rust` / `rust-win` (cargo on Windows) / `rust-xgnu` (cross-building for Windows from Linux) / `csharp` / `swift` / `ruby` / `kotlin` / `android` (generates the cores that produce Kotlin for Android into `build/android/` and links them with the NDK). `android-run` (runs the `android` output on a device connected through adb) runs only when given.

Each stage of `scripts/e2e.sh` runs only when its environment is available. The list of Rust / C# apps run on Windows is in `scripts/apps.sh`, which both `e2e.sh` and `export-windows-check.sh` use.

- **Windows DLL**: needs mingw-w64 and WSL interop.
- **C#**: needs the .NET 10 SDK. If WSL has none, Windows' `dotnet.exe` is used.
- **macOS**: `scripts/e2e-macos.sh` checks the same things on macOS (the C static library / dylib / dlopen, Rust, Swift, C#; for iOS, the C and Swift apps run on the iOS Simulator and device builds are linked).
- **Ruby**: runs when `ruby` is available. If the ffi gem is missing, it is installed into `~/.cache/spinbind/ruby-gems` (the local Ruby environment is left alone).
- **Kotlin**: generating needs a JDK (`JAVA_HOME` or `javac` on PATH). With `kotlinc` (on PATH or in the `KOTLINC` environment variable) and `java`, the apps run on the Linux JVM.
- **Android**: with `ANDROID_NDK_HOME` or `ANDROID_NDK_ROOT`, the cores that produce Kotlin are generated for Android, the C apps are linked for both ABIs, and the exported symbols, 16 KB alignment and jniLibs are checked (`android`). `android-run` pushes the C apps and the Kotlin apps (built into a jar with kotlinc and dexed with D8) to a device connected through adb (an emulator works too), runs them with `app_process` and compares the output. It needs adb, kotlinc, java, and an `r8.jar` containing D8 (the `R8_JAR` environment variable; `com.android.tools:r8` from Google's Maven).
- **Swift**: when `swift` is on PATH, or installed with swiftly in `~/.local/share/swiftly`, the apps run with `swift run` on Linux.

### CI

- `.github/workflows/ci.yml` (Linux): the `gen` job builds Spinel and generates every core, and per-language jobs (`c` / `rust` / `csharp` / `swift` / `ruby` / `kotlin`) check that output in parallel. `android` needs the Spinel source, so it runs inside the `gen` job, and the `android` job runs its output on an Android emulator (API 34, x86_64) (`android-run`).
- `.github/workflows/macos.yml` (macOS): runs `scripts/e2e-macos.sh`.
- The Spinel version is pinned by `SPINEL_COMMIT` in both workflows. Run the e2e tests locally before bumping it.

### Directory layout

| Directory | Contents |
|---|---|
| `spinbind/` | The tool itself (configuration, analysis, facade, IR, native builds) |
| `spinbind/generator/` | Generators (shim, Rust, C#, Swift, Ruby, Kotlin) |
| `spinbind/platform/` | Per-platform build rules (Linux, Windows, macOS, iOS, Android, cross-building the runtime) |
| `test/` | Unit tests |
| `test/e2e/` | Cores and apps for the end-to-end tests (`*_kotlin` are Kotlin apps; `kinds_*`: every type, `objs_*`: classes and objects, `thr_*`: cores that use threads, `inh_*`: inheritance, `blk_*` / `blkt_*`: blocks, `cb_*` / `cbt_*`: stored Procs, `conc_*`: `concurrent`) |
| `examples/` | Examples (the core, the generated files, and C / Rust / C# / Swift / Ruby / Kotlin apps; see [Examples](#examples)) |
| `scripts/` | End-to-end tests and helper scripts |

## License

MIT ([LICENSE](LICENSE))
