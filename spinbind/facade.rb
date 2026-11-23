# [spinbind] classes に書いたクラスを公開するための「ファサード」を作る。
#
# spinel --ext-entry が公開できるのはモジュールの def self.xxx だけなので、
# クラスの new と public インスタンスメソッドを、型付きのモジュール関数として包んだ
# Ruby を build/spinbind/spinbind_facade.rb に生成する:
#
#   module SpinbindFacade
#     #: (Integer) -> TodoList
#     def self.todo_list__new(cap) = TodoList.new(cap)
#     #: (TodoList, String) -> Integer
#     def self.todo_list__add(self_, title) = self_.add(title)
#   end
#
# どのメソッドが public かは `spinel --ext-class C` が出すメソッド表から、
# 定義の場所・引数名は `--emit-types` から、型は定義直前の inline RBS から取る。
require "json"

module Spinbind
  # ファサードの 1 関数が元のクラスの何に当たるか
  class FacadeFn
    attr_reader :cls, :rmeth, :role, :name, :location, :block

    # role: "ctor"（new）、"method"、"cmethod"、"fn"（ブロックを取るモジュール関数。cls はモジュール名）。
    # location は元のソースの RBS 注釈の場所。block はブロックの型（Sig）、無ければ nil
    def initialize(cls, rmeth, role, name, location, block = nil, procs = {})
      @cls = cls
      @rmeth = rmeth
      @role = role
      @name = name
      @location = location
      @block = block
      @procs = procs
    end

    # Proc 型の引数の名前 -> [その型（Sig）, nil 許容か]。ファサードの関数では、それぞれ 3 つの整数
    # （spb_<名前>_fp / spb_<名前>_ctx / spb_<名前>_rel）になっている
    attr_reader :procs
    # Proc を返すメソッドなら [その型（Sig）, nil 許容か]（ファサードの関数は Proc の表の番号を返す）
    attr_accessor :ret_proc
    # role が "proc_call" / "proc_drop"（返した Proc を呼ぶ / 手放す関数）のとき、Proc を返したメソッドの role
    attr_accessor :proc_of

    def entry
      Facade::MODULE + "." + @name
    end
  end

  module Facade
    MODULE = "SpinbindFacade"
    # ブロックの中から呼ぶ shim の関数（FFI）を宣言するモジュール
    BLOCK_MODULE = "SpinbindBlock"
    # ブロックに渡されたオブジェクトを shim に渡すためのスロット。spinel の FFI は Ruby のオブジェクトを
    # ポインタとして渡せないので、ブロックの中でスロットに入れ、shim が take_* を C から呼んで取り出す
    SLOT_MODULE = "SpinbindSlot"
    # Proc 型の引数のホストの関数ポインタと状態を持つクラス（ファイナライザで解放を知らせる）
    CALLBACK_CLASS = "SpinbindCallback"
    # メソッドが返した Proc を、ホストに渡した番号で引く表
    PROCS_MODULE = "SpinbindProcs"
    # concurrent: ホストからの依頼を実行する Spinel の Thread の組（shim の待ち行列から受け取って実行する）
    POOL_MODULE = "SpinbindPool"
    # pool の Thread の数の下限（依頼が無い間もこれだけは残る。shim の SPB__POOL_MIN はこの値から生成する）
    POOL_MIN = 2
    FILE = "spinbind_facade.rb"

    # 公開するクラスごとにメソッド表を調べ、ファサードの Ruby を書き出す。
    # [ファサードのパス, FacadeFn の配列] を返す
    def self.generate(config, tc, flags, scratch)
      warnings = []
      errors = []
      fns = []
      # ffi: SpinbindBlock の ffi_func の行、slots: SpinbindSlot の中身、takes: 公開する take_* の名前
      # helpers: Proc 型の引数のラムダを作るファサードの関数
      # registry: SpinbindProcs の中身、procfns: 返した Proc を呼ぶ / 手放すファサードの関数
      ffi = { "ffi" => [], "slots" => [], "takes" => [], "helpers" => [], "registry" => [], "procfns" => [] }
      body = ""
      # 先にクラスごとのメソッド表を作る（存在しないクラスはここでクラス名付きのエラーにする）
      tables = {}
      missing = []
      # クラス番号 -> クラス名、クラス番号 -> 親クラスの番号（継承したメソッドの定義元と、initialize をたどるのに使う）
      hier = { "names" => {}, "supers" => {} }
      config.classes.each do |cls|
        rows = method_rows(config, tc, flags, scratch, cls, hier)
        if rows.nil?
          missing.push(cls)
        else
          tables[cls] = rows
        end
      end
      unless missing.empty?
        raise Error, "[spinbind] classes のクラスが見つかりません: #{missing.join(", ")}（entry から require で届くトップレベルのクラスか確認してください）"
      end
      defs = instance_defs(config, tc, flags, scratch)
      config.classes.each do |cls|
        rows = tables[cls]
        # ブロックを取るメソッドは、ブロックなし / ありの 2 行が載る（1 行目だけを処理する）。
        # 名前はインスタンスメソッド（Cls#m）とクラスメソッド（Cls.m）で区別する（同じ名前を両方に持てる）
        with_block = rows.select { |r| r[4] }.map { |r| (r[3] ? "." : "#") + r[0] }.uniq
        seen = []
        rows.each do |r|
          name = r[0]
          key = (r[3] ? "." : "#") + name
          # 演算子（==、+、[] など）とセッター（name=）は、ファサードの関数名にも呼び出しの形にもできない
          unless plain_method_name?(name)
            unless seen.include?(key)
              warnings.push("#{cls}#{key}: 演算子とセッターはまだ公開できないので飛ばします（公開するなら普通の名前のメソッドを用意してください）")
              seen.push(key)
            end
            next
          end
          if seen.include?(key)
            next if with_block.include?(key)
            errors.push("#{cls}#{key}: 省略可能引数・可変長引数のあるメソッドは公開できません")
            next
          end
          seen.push(key)
          begin
            body += member_source(config, cls, r, defs, hier, fns, errors, warnings, with_block.include?(key), ffi)
          rescue Error => e
            errors.push("#{cls}##{name}: " + e.message)
          end
        end
        if fns.none? { |f| f.cls == cls && f.role == "ctor" }
          errors.push("#{cls}: new が見つかりません（private_class_method :new や、組み込みクラスの継承は未対応です）")
        end
      end
      # ブロックを取るモジュール関数（注釈にブロックの型があるもの）。spinel はブロックを取るメソッドを呼び出し元に
      # 埋め込んでコンパイルするので、そのままでは関数として公開できない。ファサードの中でブロックを渡して呼ぶ
      wrapped = []
      config.entries.each do |ent|
        d = defs[ent]
        next if d.nil?
        sig = Rbs.annotation_at(d.file, d.line, config.root)
        next if sig.nil? || (sig.block.nil? && sig.proc_indexes.empty? && !Rbs.proc_type?(sig.ret))
        dot = ent.index(".")
        mod = ent[0, dot]
        meth = ent[dot + 1, ent.length - dot - 1]
        fname = Names.snake(mod) + "__" + Names.meth_ident(meth)
        pp = proc_parts(config, fname, d.params, sig.params, ent, errors, ffi)
        next if pp.nil?
        call = "#{mod}.#{meth}(#{d.params.map { |n| pp[2][n] || n }.join(", ")})"
        r = sig.block.nil? ? [pp[0], pp[1], call] : block_call(config, fname, pp[0], pp[1], call, sig.block, ent, errors, ffi)
        next if r.nil?
        call = r[2]
        call = "(#{call}; nil)" if Types.base(sig.ret) == "void"
        fn = FacadeFn.new(mod, meth, "fn", fname, sig.location, sig.block, pp[3])
        pr = proc_ret(config, fn, sig, call, ent, errors, ffi, fns)
        next if pr.nil?
        fns.push(fn)
        wrapped.push(ent)
        body += fn_source(fn, mod, r[0], r[1], pr[1], pr[0])
      end

      warnings.each { |w| $stderr.puts "spinbind: 警告: " + w }
      raise Error, "公開できないクラスのメソッドがあります:\n  " + errors.join("\n  ") unless errors.empty?
      # クラスもブロックを取る関数も無く、concurrent でもなければ、ファサードは作らない（元の入口をそのまま使う）
      return [nil, [], {}, []] if fns.empty? && config.concurrent == 0

      rel = config.entry
      rel = rel[0, rel.length - 3] if rel.end_with?(".rb")
      path = File.join(scratch, FILE)
      cbclass = ""
      unless ffi["helpers"].empty?
        # 解放の関数は、ラムダを作った後に別のメソッドで作る（同じメソッドの中で作ると、ラムダと環境を共有して
        # SpinbindCallback がいつまでも回収されない）
        ffi["ffi"].push("  ffi_func :spb__cbrel_#{config.lib_name}, [:size_t, :size_t], :void\n")
        ffi["helpers"].push("  def self.spb_fin(spb_rel, spb_ctx) = proc { |_spb_id| #{BLOCK_MODULE}.spb__cbrel_#{config.lib_name}(spb_rel, spb_ctx) }\n")
        cbclass = "class #{CALLBACK_CLASS}\n" \
                  "  #: (Integer, Integer) -> void\n  def initialize(fp, ctx)\n    @fp = fp\n    @ctx = ctx\n  end\n\n" \
                  "  #: () -> Integer\n  def fp = @fp\n\n  #: () -> Integer\n  def ctx = @ctx\nend\n\n"
      end
      blocks = ffi["ffi"].empty? ? "" : "module #{BLOCK_MODULE}\n#{ffi["ffi"].join}end\n\n"
      slots = ffi["slots"].empty? ? "" : "module #{SLOT_MODULE}\n#{ffi["slots"].join}end\n\n"
      registry = ffi["registry"].empty? ? "" : "module #{PROCS_MODULE}\n  @next = 0\n#{ffi["registry"].join}end\n\n"
      pool = config.concurrent > 0 ? pool_source(config.lib_name) : ""
      File.write(path, "# Generated by spinbind. Do not edit.\n" \
                       "require_relative \"../../#{rel}\"\n\n" + slots + blocks + cbclass + registry + pool +
                       "module #{MODULE}\n#{body}#{ffi["procfns"].join}#{ffi["helpers"].join}end\n")
      hidden = ffi["takes"].map { |t| SLOT_MODULE + "." + t }
      hidden.push(POOL_MODULE + ".start") if config.concurrent > 0
      [path, fns, exported_parents(config, tables, hier), wrapped, hidden]
    end

    # concurrent: ホストからの依頼を実行する Spinel の Thread の組。各 Thread は shim の待ち行列から依頼を受け取り
    # （spb__take_<lib>。blocking: worker の上で待つ。最大 1 ms で戻るので、そのときは同じ worker のほかの Thread に順番を譲る）、
    # 実行する（spb__exec_<lib>。world の中で _try）。受け取った後、待っている Thread がほかにいなければ 1 本足す
    # （spb__grow_<lib>。同時の依頼が増えても、ブロックの中から入れ子で呼んでも、待つ Thread が常に残る）。
    # 続けて IDLE_ROUNDS 回（約 50 ms）依頼を受け取らなければ、下限より多い分は終わる（spb__retire_<lib>）。
    # hold: 依頼を終えたときに、待ち行列を見張る役を押さえたか（続けて来る依頼を、眠っている Thread を起こさずに拾う）
    def self.pool_source(lib)
      <<RB
module #{POOL_MODULE}
  ffi_func :spb__take_#{lib}, [:size_t], :size_t, blocking: true
  ffi_func :spb__grow_#{lib}, [], :size_t
  ffi_func :spb__retire_#{lib}, [], :size_t
  ffi_func :spb__exec_#{lib}, [:size_t], :size_t
  ffi_func :spb__bwait_#{lib}, [:size_t], :size_t, blocking: true

  def self.serve
    hold = 0
    idle = 0
    loop do
      r = #{POOL_MODULE}.spb__take_#{lib}(hold)
      hold = 0
      if r == 1
        idle += 1
        break if idle >= 50 && #{POOL_MODULE}.spb__retire_#{lib} == 1
        Thread.pass
      else
        idle = 0
        Thread.new { #{POOL_MODULE}.serve } if #{POOL_MODULE}.spb__grow_#{lib} == 1
        hold = #{POOL_MODULE}.spb__exec_#{lib}(r)
      end
    end
    nil
  end

  # ブロック・Proc のホストの関数が終わるのを待つ（最大 1 ms ずつ。その合間に同じ worker のほかの Thread に順番を譲る）
  def self.await(j)
    while #{POOL_MODULE}.spb__bwait_#{lib}(j) == 0
      Thread.pass
    end
    nil
  end

  #: (Integer) -> Integer
  def self.start(n)
    i = 0
    while i < n
      Thread.new { #{POOL_MODULE}.serve }
      i += 1
    end
    n
  end
end

RB
    end

    # ブロックの引数・戻り値の型と、FFI の型・ブロックの中で渡す式。整数とポインタは :size_t で渡す
    # （FFI の :long は C の long で、Windows では 32 ビットになる。:size_t はどちらでも 64 ビット）
    BLOCK_ARG_KINDS = ["int", "float", "bool", "str", "obj"]
    BLOCK_RET_FFI = { "void" => ":void", "int" => ":size_t", "float" => ":double", "bool" => ":bool", "str" => ":binstr" }

    # ブロックを取るメソッドの呼び出しを、ファサードでブロック付きにする。ブロックの中では、FFI で shim の関数
    # spb__blk_<lib>_<ファサードの関数名> を呼び、それがホストの関数を呼ぶ。ホストの関数ポインタと状態は、
    # ファサードの関数の末尾の 2 つの整数（spb_blk_fp / spb_blk_ctx）で受け取る。
    # [ファサードの引数名, 引数の RBS, ブロック付きの呼び出し] を返す（対応していない型ならエラーを積んで nil）
    def self.block_call(config, fname, names, rbs_params, call, block, label, errors, ffi)
      g = block_glue(config, fname, "spb__blk_" + config.lib_name + "_" + fname, block, label, errors, ffi, "spb_blk_fp", "spb_blk_ctx")
      return nil if g.nil?
      bl = g[0].empty? ? "" : "|#{g[0].join(", ")}| "
      call2 = "#{call} { #{bl}#{g[1]} }"
      [names + ["spb_blk_fp", "spb_blk_ctx"], rbs_params + ["Integer", "Integer"], call2]
    end

    # ブロック（またはラムダ）の中身: 引数をスロットに入れるか FFI の引数にして、shim の関数 ffn を呼ぶ。
    # ffn の宣言を ffi["ffi"] に積み、[ブロックの引数名, 中身の式] を返す（対応していない型ならエラーを積んで nil）。
    # id はスロットの名前に使う（shim の sp_SpinbindSlot_s_take_<id>_<i> と合わせる）
    def self.block_glue(config, id, ffn, block, label, errors, ffi, fp, ctx)
      specs = []
      args = []
      bnames = []
      puts_ = []
      i = 0
      while i < block.params.length
        p = block.params[i]
        k = Types.kind_of(p, config.classes)
        b = "spb_b#{i}"
        bnames.push(b)
        if k.nil? || k[1] || !BLOCK_ARG_KINDS.include?(k[0])
          errors.push("#{label}: ブロックの引数の型 `#{p}` は受け渡せません（Integer / Float / bool / String / classes のクラス。nil 許容は不可）")
          return nil
        end
        if k[0] == "int"
          specs.push(":size_t")
          args.push(b)
        elsif k[0] == "float"
          specs.push(":double")
          args.push(b)
        elsif k[0] == "bool"
          specs.push(":bool")
          args.push(b)
        elsif k[0] == "str"
          specs.push(":binstr", ":size_t")
          args.push(b, b + ".bytesize")
        else
          # オブジェクトはスロット経由（FFI の引数にはしない）
          slot = "#{id}_#{i}"
          ffi["slots"].push("  @#{slot} = nil\n" \
                            "  #: (#{k[2]}) -> void\n  def self.put_#{slot}(o) = (@#{slot} = o; nil)\n" \
                            "  #: () -> #{k[2]}?\n  def self.take_#{slot} = (v = @#{slot}; @#{slot} = nil; v)\n")
          ffi["takes"].push("take_" + slot)
          puts_.push("#{SLOT_MODULE}.put_#{slot}(#{b}); ")
        end
        i += 1
      end
      rk = Types.base(block.ret) == "void" ? ["void", false, ""] : Types.kind_of(block.ret, config.classes)
      ret = rk.nil? || rk[1] ? nil : BLOCK_RET_FFI[rk[0]]
      if ret.nil?
        errors.push("#{label}: ブロックの戻り値の型 `#{block.ret}` は受け渡せません（void / Integer / Float / bool / String）")
        return nil
      end
      if config.concurrent > 0
        # concurrent: ホストの関数の実行を、依頼を出す（ffn）、終わるのを待つ（SpinbindPool.await。C の中で待ち続けずに
        # 同じ worker のほかの Thread に順番を譲る）、結果を受け取る（ffn__end。ホストの例外はここで raise）に分ける
        ffi["ffi"].push("  ffi_func :#{ffn}, [:size_t, :size_t#{specs.map { |x| ", " + x }.join}], :size_t\n")
        ffi["ffi"].push("  ffi_func :#{ffn}__end, [:size_t], #{ret}\n")
        return [bnames, "#{puts_.join}spb_j = #{BLOCK_MODULE}.#{ffn}(#{fp}, #{ctx}#{args.map { |x| ", " + x }.join}); " \
                        "#{POOL_MODULE}.await(spb_j); #{BLOCK_MODULE}.#{ffn}__end(spb_j)"]
      end
      ffi["ffi"].push("  ffi_func :#{ffn}, [:size_t, :size_t#{specs.map { |x| ", " + x }.join}], #{ret}\n")
      [bnames, "#{puts_.join}#{BLOCK_MODULE}.#{ffn}(#{fp}, #{ctx}#{args.map { |x| ", " + x }.join})"]
    end

    # Proc 型の引数（コアが保存して後で呼ぶもの）を、ホストの関数ポインタ・状態・解放の関数の 3 つの整数
    # （spb_<名前>_fp / _ctx / _rel）に置き換える。元のメソッドには、ファサードの中で作ったラムダを渡す。
    # ラムダは関数ポインタと状態を SpinbindCallback に入れて閉じ込め、そのファイナライザがホストに解放を知らせる
    # （ラムダが GC で回収されると SpinbindCallback も回収される）。
    # [ファサードの引数名, 引数の RBS, 元の引数名 -> 渡す式, 名前 -> Sig] を返す（エラーなら nil）
    def self.proc_parts(config, fname, names, rbs, label, errors, ffi)
      out_n = []
      out_r = []
      argmap = {}
      procs = {}
      lib = config.lib_name
      names.each_with_index do |n, i|
        t = rbs[i]
        if t.nil? || !Rbs.proc_type?(t)
          out_n.push(n)
          out_r.push(t)
          next
        end
        psig = Rbs.proc_sig(t, label)
        unless psig.block.nil?
          errors.push("#{label}: ブロックを取る Proc 型はまだ公開できません")
          return nil
        end
        id = fname + "_" + n
        g = block_glue(config, id, "spb__cb_#{lib}_#{id}", psig, "#{label} の引数 #{n}", errors, ffi, "spb_h.fp", "spb_h.ctx")
        return nil if g.nil?
        lam = g[0].empty? ? "-> { #{g[1]} }" : "->(#{g[0].join(", ")}) { #{g[1]} }"
        ffi["helpers"].push("  def self.spb_mk_#{id}(spb_fp, spb_ctx, spb_rel)\n" \
                            "    spb_h = #{CALLBACK_CLASS}.new(spb_fp, spb_ctx)\n" \
                            "    ObjectSpace.define_finalizer(spb_h, #{MODULE}.spb_fin(spb_rel, spb_ctx))\n" \
                            "    #{lam}\n  end\n")
        out_n.push("spb_#{n}_fp", "spb_#{n}_ctx", "spb_#{n}_rel")
        out_r.push("Integer", "Integer", "Integer")
        mk = "#{MODULE}.spb_mk_#{id}(spb_#{n}_fp, spb_#{n}_ctx, spb_#{n}_rel)"
        # nil 許容の Proc: ホストが関数ポインタに NULL（0）を渡したら nil
        argmap[n] = Rbs.nullable_proc?(t) ? "(spb_#{n}_fp == 0 ? nil : #{mk})" : mk
        procs[n] = [psig, Rbs.nullable_proc?(t)]
      end
      [out_n, out_r, argmap, procs]
    end

    # 公開クラスごとの、一番近い「公開された祖先のクラス」（無ければ ""）。親を公開していなければ、
    # さらに上をたどる（Puppy < Dog < Animal で Dog を公開しなければ、Puppy の親は Animal）
    def self.exported_parents(config, tables, hier)
      parents = {}
      config.classes.each do |cls|
        rows = tables[cls]
        parent = ""
        unless rows.nil? || rows.empty?
          cur = hier["supers"][rows[0][5]]
          while parent == "" && !cur.nil? && cur >= 0
            n = hier["names"][cur]
            break if n.nil?
            parent = n if config.classes.include?(n)
            cur = hier["supers"][cur]
          end
        end
        parents[cls] = parent
      end
      parents
    end

    # クラスメソッド（def self.xxx）。ファサードの関数から Cls.xxx を呼ぶ（子クラスなら子から呼ぶので、
    # 継承したクラスメソッドの中の new や self も子クラスになる）。注釈は定義したクラスから親をたどって探す
    # （spinel は子クラス向けに別の実装を作ることがあり、表の定義元が def のあるクラスと違うことがある）
    def self.cmethod_source(config, cls, r, defs, hier, fns, errors, warnings, takes_block, ffi)
      name = r[0]
      d = nil
      cur = r[2]
      while d.nil? && !cur.nil? && cur >= 0
        cname = hier["names"][cur]
        break if cname.nil?
        d = defs[cname + "." + name]
        cur = hier["supers"][cur]
      end
      if d.nil?
        errors.push("#{cls}.#{name}: クラスメソッドの定義が見つかりません（def self.#{name} で定義してください）")
        return ""
      end
      sig = Rbs.annotation_at(d.file, d.line, config.root)
      if sig.nil?
        errors.push("#{cls}.#{name}: inline RBS 注釈がありません（spinel の推論では `#: #{d.signature}`。公開しないなら private_class_method にしてください）")
        return ""
      end
      fname = Names.snake(cls) + "__s__" + Names.meth_ident(name)
      pp = proc_parts(config, fname, d.params, sig.params, "#{cls}.#{name}", errors, ffi)
      return "" if pp.nil?
      call = "#{cls}.#{name}(#{d.params.map { |n| pp[2][n] || n }.join(", ")})"
      b = block_parts(config, "#{cls}.#{name}", fname, pp[0], pp[1], call, sig, takes_block, errors, warnings, ffi)
      return "" if b.nil?
      call = b[2]
      call = "(#{call}; nil)" if Types.base(sig.ret) == "void"
      fn = FacadeFn.new(cls, name, "cmethod", fname, sig.location, sig.block, pp[3])
      pr = proc_ret(config, fn, sig, call, "#{cls}.#{name}", errors, ffi, fns)
      return "" if pr.nil?
      fns.push(fn)
      fn_source(fn, cls, b[0], b[1], pr[1], pr[0])
    end

    # 識別子として使えるメソッド名か（英小文字か _ で始まり、英数字と _、末尾に ? か ! が 1 つ付いてもよい）
    def self.plain_method_name?(name)
      return false if name.empty?
      first = name[0]
      return false unless (first >= "a" && first <= "z") || first == "_"
      last = name.length - 1
      i = 0
      while i < name.length
        ch = name[i]
        ok = (ch >= "a" && ch <= "z") || (ch >= "A" && ch <= "Z") || (ch >= "0" && ch <= "9") || ch == "_"
        ok = true if i == last && i > 0 && (ch == "?" || ch == "!")
        return false unless ok
        i += 1
      end
      true
    end

    # メソッド表の 1 行分のファサード関数の Ruby を返す（公開しないなら ""）
    def self.member_source(config, cls, r, defs, hier, fns, errors, warnings, takes_block, ffi)
      name = r[0]
      if r[3]
        return cmethod_source(config, cls, r, defs, hier, fns, errors, warnings, takes_block, ffi) unless name == "new"
        # initialize は、無ければ親クラスをたどって探す（継承した initialize の引数を使う）
        d = nil
        cur = r[5]
        while d.nil? && !cur.nil? && cur >= 0
          cname = hier["names"][cur]
          break if cname.nil?
          d = defs[cname + "#initialize"]
          cur = hier["supers"][cur]
        end
        sig = d.nil? ? Sig.new([], "void", "#{cls}.new") : Rbs.annotation_at(d.file, d.line, config.root)
        if sig.nil?
          errors.push("#{cls}#initialize: inline RBS 注釈がありません（spinel の推論では `#: #{d.signature}`。戻り値は void と書いてください）")
          return ""
        end
        params = d.nil? ? [] : d.params
        fname = Names.snake(cls) + "__new"
        pp = proc_parts(config, fname, params, sig.params, "#{cls}.new", errors, ffi)
        return "" if pp.nil?
        fn = FacadeFn.new(cls, "new", "ctor", fname, sig.location, nil, pp[3])
        fns.push(fn)
        return fn_source(fn, cls, pp[0], pp[1], cls, "#{cls}.new(#{params.map { |n| pp[2][n] || n }.join(", ")})")
      end
      # 継承したメソッドは、定義したクラス（表の 3 列目の番号）の def から注釈を取る
      owner = cls
      if r[2] != r[5]
        owner = hier["names"][r[2]]
        if owner.nil?
          warnings.push("#{cls}##{name}: 継承したメソッドの定義元のクラスが分からないので飛ばします")
          return ""
        end
      end
      d = defs[owner + "#" + name]
      if d.nil?
        warnings.push("#{cls}##{name}: def で定義されていないメソッド（attr_* など）はまだ公開できないので飛ばします")
        return ""
      end
      sig = Rbs.annotation_at(d.file, d.line, config.root)
      if sig.nil?
        errors.push("#{cls}##{name}: inline RBS 注釈がありません（spinel の推論では `#: #{d.signature}`。公開しないなら private にしてください）")
        return ""
      end
      fname = Names.snake(cls) + "__" + Names.meth_ident(name)
      pp = proc_parts(config, fname, ["self_"] + d.params, [cls] + sig.params, "#{cls}##{name}", errors, ffi)
      return "" if pp.nil?
      call = "self_.#{name}(#{d.params.map { |n| pp[2][n] || n }.join(", ")})"
      b = block_parts(config, "#{cls}##{name}", fname, pp[0], pp[1], call, sig, takes_block, errors, warnings, ffi)
      return "" if b.nil?
      call = b[2]
      call = "(#{call}; nil)" if Types.base(sig.ret) == "void"
      fn = FacadeFn.new(cls, name, "method", fname, sig.location, sig.block, pp[3])
      pr = proc_ret(config, fn, sig, call, "#{cls}##{name}", errors, ffi, fns)
      return "" if pr.nil?
      fns.push(fn)
      fn_source(fn, cls, b[0], b[1], pr[1], pr[0])
    end

    # ブロックを取るかどうかに応じて、ファサードの引数と呼び出しを決める（[引数名, 引数の RBS, 呼び出し]、飛ばすなら nil）
    def self.block_parts(config, label, fname, names, rbs, call, sig, takes_block, errors, warnings, ffi)
      if takes_block && sig.block.nil?
        warnings.push("#{label}: ブロックを取るメソッドは、注釈にブロックの型（`#: (...) { (T) -> U } -> R`）を書くと公開できます。今は飛ばします")
        return nil
      end
      if !takes_block && !sig.block.nil?
        errors.push("#{label}: 注釈にブロックの型がありますが、メソッドはブロックを取りません（yield も &block もありません）")
        return nil
      end
      return [names, rbs, call] if sig.block.nil?
      block_call(config, fname, names, rbs, call, sig.block, label, errors, ffi)
    end

    # Proc を返すメソッド。返した Proc を SpinbindProcs の表に入れて番号（Integer。nil なら 0）を返すようにし、
    # 番号の Proc を呼ぶ関数（<関数名>__call）と手放す関数（<関数名>__drop）をファサードに足す。
    # [呼び出し, ファサードの関数の戻り値の RBS] を返す（Proc を返さないならそのまま。エラーなら nil）
    def self.proc_ret(config, fn, sig, call, label, errors, ffi, fns)
      t = sig.ret
      return [call, t] unless Rbs.proc_type?(t)
      psig = Rbs.proc_sig(t, label)
      unless psig.block.nil?
        errors.push("#{label}: ブロックを取る Proc 型はまだ返せません")
        return nil
      end
      nullable = Rbs.nullable_proc?(t)
      id = fn.name
      ffi["registry"].push("  @p_#{id} = {}\n" \
                           "  def self.put_#{id}(pr) = (k = (@next || 0) + 1; @next = k; @p_#{id}[k] = pr; k)\n" \
                           "  def self.get_#{id}(k) = @p_#{id}[k]\n" \
                           "  def self.drop_#{id}(k) = (@p_#{id}.delete(k); nil)\n")
      put = "#{PROCS_MODULE}.put_#{id}"
      call2 = nullable ? "(spb_r = #{call}; spb_r.nil? ? 0 : #{put}(spb_r))" : "#{put}(#{call})"
      fn.ret_proc = [psig, nullable]
      args = psig.params.each_index.map { |i| "a#{i}" }
      ccall = "#{PROCS_MODULE}.get_#{id}(id).call(#{args.join(", ")})"
      ccall = "(#{ccall}; nil)" if Types.base(psig.ret) == "void"
      cfn = FacadeFn.new(fn.cls, fn.rmeth, "proc_call", id + "__call", sig.location)
      cfn.proc_of = fn.role
      dfn = FacadeFn.new(fn.cls, fn.rmeth, "proc_drop", id + "__drop", sig.location)
      dfn.proc_of = fn.role
      fns.push(cfn, dfn)
      ffi["procfns"].push(fn_source(cfn, fn.cls, ["id"] + args, ["Integer"] + psig.params, psig.ret, ccall),
                          fn_source(dfn, fn.cls, ["id"], ["Integer"], "void", "#{PROCS_MODULE}.drop_#{id}(id)"))
      [call2, "Integer"]
    end

    def self.fn_source(fn, cls, names, rbs_params, rbs_ret, call)
      ret = rbs_ret
      "  #: (#{rbs_params.join(", ")}) -> #{ret}\n" \
        "  def self.#{fn.name}(#{names.join(", ")}) = #{call}\n"
    end

    # `spinel --ext-class <cls> -c` のメソッド表を読む。
    # 各行は [名前, 引数の数, 定義したクラスの id, 特異メソッドか, ブロックを取るか, このクラスの id]。
    # クラスが見つからないなど spinel が失敗したら nil
    def self.method_rows(config, tc, flags, scratch, cls, hier)
      out = File.join(scratch, "classes_" + cls + ".c")
      cmd = Util.shq(tc.spinel) + " " + flags + " " + Util.shq(config.entry_path) +
            " -c --no-line-map --force --ext-init spb_discover --ext-class " + Util.shq(cls) +
            " -o " + Util.shq(out) + " > /dev/null"
      # 失敗したら nil（spinel のエラーは表示しない。呼び出し側でクラス名付きのエラーにする）
      return nil unless Util.run(cmd + " 2> /dev/null", false)
      text = File.read(out)
      rows = []
      own = -1
      text.split("\n").each do |line|
        l = line.strip
        tab = "static const sp_ext_method sp_extm_tab_"
        if l.start_with?(tab)
          own = l[tab.length, l.length - tab.length].to_i
          next
        end
        next unless l.start_with?("{ (&(\"\\xff\" \"")
        q = l.index("\")[1]), ")
        next if q.nil?
        name = l[13, q - 13]
        cols = l[q + 8, l.length - q - 8].split(",").map { |x| x.strip }
        # cols: 引数の数, 定義したクラス, 特異メソッドか, サンク, ブロックか }
        rows.push([name, cols[0].to_i, cols[1].to_i, cols[2] == "1", cols[4].to_s.start_with?("1"), own])
      end
      raise Error, "クラス #{cls} のメソッド表を読めませんでした（spinel の出力形式が変わった可能性があります）" if own < 0
      read_hierarchy(text, hier)
      rows
    end

    # 生成 C の sp_class_to_s（`case 1:return SPL("Dog");`）と sp_class_superclass（`case 1: return ((sp_Class){0});`）
    # から、クラス番号 -> 名前と、クラス番号 -> 親クラスの番号を読む（ユーザーのクラスは番号が 0 以上）
    def self.read_hierarchy(text, hier)
      in_super = false
      text.split("\n").each do |line|
        if line.include?("const char *sp_class_to_s(sp_Class c)")
          pos = 0
          while (i = line.index("case ", pos))
            colon = line.index(":return SPL(\"", i)
            break if colon.nil?
            id = line[i + 5, colon - i - 5].strip
            q = colon + 13
            e = line.index("\")", q)
            break if e.nil?
            hier["names"][id.to_i] = line[q, e - q] if digits?(id)
            pos = e
          end
        end
        in_super = true if line.include?("sp_Class sp_class_superclass(sp_Class c)")
        if in_super
          l = line.strip
          in_super = false if l == "}"
          if l.start_with?("case ") && l.include?(": return ((sp_Class){")
            colon = l.index(":")
            id = l[5, colon - 5].strip
            b = l.index("{", colon) + 1
            e = l.index("}", b)
            pid = l[b, e - b].strip
            hier["supers"][id.to_i] = pid.to_i if digits?(id) && (digits?(pid) || (pid.start_with?("-") && digits?(pid[1, pid.length - 1])))
          end
        end
      end
    end

    def self.digits?(s)
      return false if s.empty?
      s.each_char { |c| return false unless c >= "0" && c <= "9" }
      true
    end

    # `--emit-types --ext-class` から、公開候補クラスのインスタンスメソッドの定義情報を集める（"Cls#meth" => DefInfo）
    def self.instance_defs(config, tc, flags, scratch)
      out = File.join(scratch, "classes_types.json")
      # モジュール関数（entries）も、ブロックを取るかを注釈から調べるので、--ext-entry で残す
      cmd = Util.shq(tc.spinel) + " " + flags + " " + Util.shq(config.entry_path) + " --emit-types --ext-init spb_discover"
      cmd += " --ext-class " + Util.shq(config.classes.join(",")) unless config.classes.empty?
      cmd += " --ext-entry " + Util.shq(config.entries.join(",")) unless config.entries.empty?
      cmd += " -o " + Util.shq(out) + " > /dev/null 2> /dev/null"
      raise Error, "spinel --emit-types（クラスの解析）に失敗しました" unless Util.run(cmd, false)
      types = JSON.parse(File.read(out))["types"]
      found = {}
      i = 0
      while i < types.length
        t = types[i]
        # 公開しない親クラスの def も集める（子クラスに継承したメソッドの注釈を、定義元から取るため）。
        # インスタンスメソッドは "Cls#meth"、クラスメソッドは "Cls.meth" で引く
        if t["kind"] == "DefNode" && t["owner"].to_s != ""
          sig = Rbs.parse_sig(t["signature"].to_s, "spinel の推論")
          # 引数のレコードは DefNode の直後に、引数の数だけ並ぶ
          params = []
          j = i + 1
          while j < types.length && params.length < sig.params.length
            params.push(types[j]["name"].to_s) if types[j]["kind"].to_s.end_with?("ParameterNode")
            j += 1
          end
          file = t["file"].to_s
          file = File.expand_path(file, config.root) unless file.start_with?("/")
          sep = t["singleton"] == true ? "." : "#"
          found[t["owner"].to_s + sep + t["name"].to_s] = DefInfo.new(file, t["line"].to_i, t["signature"].to_s, params)
        end
        i += 1
      end
      found
    end
  end
end
