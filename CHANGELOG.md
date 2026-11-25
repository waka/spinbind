# Changelog

All notable changes to spinbind are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0] - 2026-11-27

The first public release.

### Added

- `spin run spinbind` generates native libraries and bindings from a Spinel core. It is configured by a `[spinbind]` section in the core's `spin.toml` and started from the core's `bin/spinbind.rb`.
- Native libraries with a flat C ABI header (`bindings/native/<lib>.h`) that exports only `spb_<lib>_*` symbols:
  - Linux (x64 / arm64): `.so` and `.a`
  - Windows (x64): `.dll`, cross-built on Linux or WSL with mingw-w64 (clang and lld are used when available)
  - macOS (arm64 / x64): `.dylib` and `.a`, built on macOS
- Bindings for:
  - Rust (a crate that links the static library; Windows through `raw-dylib` or mingw)
  - C# (a project that copies the native library into the app's output)
  - Swift (a SwiftPM package; an xcframework on macOS)
  - Ruby (a gem that calls the C ABI through the ffi gem)
  - C (the header and libraries directly)
- Types: Integer, Float, bool, String, nilable types, arrays of Integer / Float / String, and Hashes keyed by String or Integer. Exported methods must have inline RBS annotations.
- Classes listed in `[spinbind] classes`: `new`, instance methods, class methods, inheritance, and arrays and Hashes of objects, passed as reference-counted handles.
- Blocks that are used up within a call, Procs that the core stores and calls later, and Procs that the core returns.
- Ruby exceptions mapped to each language's exceptions or error values.
- Cores that use `Thread` / `Mutex` / `Queue`, run on a dedicated dispatch thread, and `[spinbind] concurrent` to run host calls on a pool of Spinel Threads.
- Async versions of functions for Swift (`async throws`) and C# (`XxxAsync`).
- All errors in a core (missing annotations, unsupported types, name collisions) are reported at once, before anything is generated.
- Alpha:
  - iOS (arm64 devices and Apple Silicon simulators): static libraries in the Swift package's xcframework, built on macOS
  - Android (arm64-v8a / x86_64, API 34 or later): shared libraries built with the NDK on Linux or macOS
  - Kotlin bindings through JNI, for Android and the JVM on Linux and macOS

### Requirements

- Spinel `2026.10.25+7675` (commit [ff8ee97e2](https://github.com/matz/spinel/commit/ff8ee97e214f33fc1f5b9d6226f18e6c15aa6893)) or later, with the PIC runtime (`make runtime-pic`). CI uses `2026.10.25+7754` (commit [b535b42d1](https://github.com/matz/spinel/commit/b535b42d139a6dc9edfe9b9c10e08fb2149fe481)).

See the [README](README.md) for requirements per platform and language, and its Caveats section for known limitations.

[0.1.0]: https://github.com/waka/spinbind/releases/tag/v0.1.0
