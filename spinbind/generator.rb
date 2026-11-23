# 生成器（spinbind/generator/*.rb）を入れるモジュール。
#   Shim: 平坦な C ABI の shim（.c と公開ヘッダ）。Rust / Csharp / Swift / Ruby: 各言語のバインディング
# 各ファイルは module Generator::Xxx と書く（生成するコードのテンプレートの字下げを変えないため）
module Spinbind
  module Generator
  end
end
