# Generates the Kotlin (JNI) binding. Alpha.
#
# - Kotlin sources go in bindings/kotlin/src/<package>/. Ruby modules become objects, public classes become
#   classes, exceptions SpinelException, nilable types T?. Integer is Long, Float is Double
# - spinbind generates the JNI glue (C) and links it into the native library (lib<lib>.so / .dylib), which
#   Kotlin loads with System.loadLibrary("<lib>"). The glue is only built for Linux, macOS and Android
# - Strings cross as UTF-8 ByteArrays (JNI's NewStringUTF uses modified UTF-8, so it is avoided)
# - Objects are released by a Cleaner (or early by close()); reachabilityFence keeps them alive during a call
# - Android builds are copied to bindings/kotlin/jniLibs/<ABI>/lib<lib>.so (to add to the app's jniLibs)
# - Blocks and Procs are Kotlin function types. A per-type adapter (SpbCb<n>_<arg>) has a `call` that the
#   glue's trampoline invokes over JNI. A thread not attached to the JVM is attached as a daemon (Procs may be
#   called from a core Thread). Failures return SpbFail and become Ruby exceptions
# - A Proc returned by a method is wrapped in a <Owner><Method>Proc class, called with invoke and released
#   by a Cleaner or close()
module Spinbind
  module Generator::Kotlin
    KEYWORDS = ["as", "break", "class", "continue", "do", "else", "false", "for", "fun", "if", "in", "interface", "is",
                "null", "object", "package", "return", "super", "this", "throw", "true", "try", "typealias", "typeof",
                "val", "var", "when", "while"]
    # Android ABI names (the jniLibs directory names)
    ANDROID_ABIS = { "android-arm64" => "arm64-v8a", "android-x64" => "x86_64" }

    def self.ident(name)
      KEYWORDS.include?(name) ? "`" + name + "`" : name
    end

    # Ruby method name -> Kotlin function name (valid? -> isValid, save! -> saveBang)
    def self.func_name(meth)
      return ident("is" + Names.pascal(meth[0, meth.length - 1])) if meth.end_with?("?")
      return ident(Names.camel(meth[0, meth.length - 1]) + "Bang") if meth.end_with?("!")
      ident(Names.camel(meth))
    end

    def self.param_name(p)
      ident(Names.camel(p.name))
    end

    # Platforms that get the JNI glue (by rid prefix)
    def self.jni_platform?(rid)
      rid.start_with?("linux-") || rid.start_with?("osx-") || rid.start_with?("android-")
    end

    # Entries the glue exposes; index i is SpbNative.f<i> (includes the call/drop functions for returned Procs)
    def self.natives(model)
      model.entries
    end

    # Adapter class name for a block/Proc (suffix is "b" for a block, or the argument position for a Proc)
    def self.cb_class(idx, suffix)
      "SpbCb" + idx.to_s + "_" + suffix.to_s
    end

    def self.cb_arg_type(t)
      { "int" => "Long", "float" => "Double", "bool" => "Boolean", "str" => "String" }[t.kind] || t.cls
    end

    def self.cb_ret_type(t)
      t.kind == "void" ? "Unit" : cb_arg_type(t)
    end

    def self.fn_type(bsig)
      "(#{bsig.params.map { |t| cb_arg_type(t) }.join(", ")}) -> #{cb_ret_type(bsig.ret)}"
    end

    # JNI signature of the adapter's `call`, and the Kotlin parameter type it receives
    def self.cb_jni_sig(bsig)
      "(" + bsig.params.map { |t| { "int" => "J", "float" => "D", "bool" => "Z", "str" => "[B" }[t.kind] || "J" }.join + ")Ljava/lang/Object;"
    end

    def self.cb_native_type(t)
      { "int" => "Long", "float" => "Double", "bool" => "Boolean", "str" => "ByteArray" }[t.kind] || "Long"
    end

    # ---- JNI names ----

    # JNI name mangling for package/class (_ -> _1, . -> _)
    def self.jni_mangle(s)
      out = ""
      s.each_char do |c|
        if c == "_"
          out += "_1"
        elsif c == "."
          out += "_"
        else
          out += c
        end
      end
      out
    end

    def self.jni_func(config, name)
      "Java_" + jni_mangle(config.kotlin_package) + "_SpbNative_" + name
    end

    # Exported glue functions
    def self.jni_exports(config, model)
      out = []
      natives(model).each_with_index { |_e, i| out.push(jni_func(config, "f" + i.to_s)) }
      out.push(jni_func(config, "release"), jni_func(config, "retain"))
      out.push(jni_func(config, "classOf")) unless model.classes.empty?
      out
    end

    # -I flags for the JDK's jni.h on Linux/macOS (from JAVA_HOME or the javac on PATH).
    # Not needed on Android: the NDK sysroot has jni.h
    def self.jni_cflags(rid, scratch)
      return [] if rid.start_with?("android-")
      home = ENV["JAVA_HOME"].to_s
      if home == ""
        javac = Util.which("javac")
        if javac != ""
          real = Util.capture("readlink -f " + Util.shq(javac), scratch).to_s
          real = javac if real == ""
          home = File.dirname(File.dirname(real))
        end
      end
      inc = File.join(home, "include")
      if home == "" || !File.exist?(File.join(inc, "jni.h"))
        raise Error, "building the Kotlin glue (JNI) for #{rid} needs the JDK's jni.h (set JAVA_HOME to the JDK directory or put javac on PATH)"
      end
      md = rid.start_with?("osx-") ? "darwin" : "linux"
      ["-I" + Util.shq(inc), "-I" + Util.shq(File.join(inc, md))]
    end

    # ---- Kotlin types ----

    def self.kt_type(t)
      base = case t.kind
             when "int" then "Long"
             when "float" then "Double"
             when "bool" then "Boolean"
             when "str" then "String"
             when "int_array" then "List<Long>"
             when "float_array" then "List<Double>"
             when "str_array" then "List<String>"
             when "str_int_hash" then "Map<String, Long>"
             when "str_str_hash" then "Map<String, String>"
             when "int_int_hash" then "Map<Long, Long>"
             when "int_str_hash" then "Map<Long, String>"
             when "obj" then t.cls
             when "obj_array" then "List<#{t.cls}>"
             when "str_obj_hash" then "Map<String, #{t.cls}>"
             when "int_obj_hash" then "Map<Long, #{t.cls}>"
             when "proc" then "(#{fn_type(t.sig)})"
             else raise Error, "Kotlin does not support type `#{t.rbs}` yet"
             end
      t.nullable ? base + "?" : base
    end

    # Key and value kinds of a Hash ("str" / "int" / "obj")
    def self.hash_parts(kind)
      return ["str", "int"] if kind == "str_int_hash"
      return ["str", "str"] if kind == "str_str_hash"
      return ["int", "int"] if kind == "int_int_hash"
      return ["int", "str"] if kind == "int_str_hash"
      return ["str", "obj"] if kind == "str_obj_hash"
      ["int", "obj"]
    end

    # JNI array type for elements: [Kotlin external type, C type]
    def self.elem_native(part)
      part == "str" ? ["Array<ByteArray>", "jobjectArray"] : ["LongArray", "jlongArray"]
    end

    # ---- Per entry: Kotlin external declaration, C glue, Kotlin call ----

    # Per argument: external params (Kotlin), glue params (C), Kotlin argument expressions and glue conversions
    class Plan
      attr_reader :kparams, :cparams, :kargs, :cdecls, :cpre, :cargs, :cfree, :fences, :late, :cbs

      def initialize
        @late = []   # statements right before the call (block/Proc global refs, so a failure preparing other args cannot leak them)
        @cbs = []    # blocks/Procs needing a trampoline: [adapter class name, BlockSig]
        @kparams = []
        @cparams = []
        @kargs = []
        @cdecls = []
        @cpre = []
        @cargs = []
        @cfree = []
        @fences = []
      end
    end

    def self.plan(e, idx)
      pl = Plan.new
      e.host_params.each_with_index do |p, i|
        t = p.ty
        n = param_name(p)
        a = "a" + i.to_s
        nn = t.nullable
        case t.kind
        when "int", "float", "bool"
          kt = { "int" => "Long", "float" => "Double", "bool" => "Boolean" }[t.kind]
          jt = { "int" => "jlong", "float" => "jdouble", "bool" => "jboolean" }[t.kind]
          zero = { "int" => "0L", "float" => "0.0", "bool" => "false" }[t.kind]
          pl.kparams.push("#{a}: #{kt}")
          pl.cparams.push("#{jt} #{a}")
          pl.kargs.push(nn ? "#{n} ?: #{zero}" : n)
          pl.cargs.push(t.kind == "int" ? "(int64_t)#{a}" : (t.kind == "float" ? "(double)#{a}" : "(uint8_t)(#{a} ? 1 : 0)"))
          if nn
            pl.kparams.push("#{a}Nil: Boolean")
            pl.cparams.push("jboolean #{a}_nil")
            pl.kargs.push("#{n} == null")
            pl.cargs.push("(uint8_t)(#{a}_nil ? 1 : 0)")
          end
        when "str"
          pl.kparams.push("#{a}: ByteArray?")
          pl.cparams.push("jbyteArray #{a}")
          pl.kargs.push(nn ? "#{n}?.encodeToByteArray()" : "#{n}.encodeToByteArray()")
          pl.cdecls.push("spbj_buf b#{i} = {0};")
          pl.cpre.push("if (!spbj_get_bytes(env, #{a}, &b#{i})) goto done;")
          pl.cargs.push("b#{i}.ptr", "b#{i}.len")
          pl.cargs.push("b#{i}.nil") if nn
          pl.cfree.push("free(b#{i}.ptr);")
        when "int_array", "float_array"
          ints = t.kind == "int_array"
          pl.kparams.push("#{a}: #{ints ? "LongArray" : "DoubleArray"}?")
          pl.cparams.push("#{ints ? "jlongArray" : "jdoubleArray"} #{a}")
          conv = ints ? "toLongArray()" : "toDoubleArray()"
          pl.kargs.push(nn ? "#{n}?.#{conv}" : "#{n}.#{conv}")
          pl.cdecls.push("spbj_nums b#{i} = {0};")
          pl.cpre.push("if (!spbj_get_#{ints ? "longs" : "doubles"}(env, #{a}, &b#{i})) goto done;")
          pl.cargs.push("(const #{ints ? "int64_t" : "double"} *)b#{i}.ptr", "b#{i}.len")
          pl.cargs.push("b#{i}.nil") if nn
          pl.cfree.push("free(b#{i}.ptr);")
        when "str_array"
          pl.kparams.push("#{a}: Array<ByteArray>?")
          pl.cparams.push("jobjectArray #{a}")
          pl.kargs.push(nn ? "#{n}?.let { spbEnc(it) }" : "spbEnc(#{n})")
          pl.cdecls.push("spbj_strs b#{i} = {0};")
          pl.cpre.push("if (!spbj_get_strs(env, #{a}, &b#{i})) goto done;")
          pl.cargs.push("(const uint8_t *const *)b#{i}.ptrs", "b#{i}.lens", "b#{i}.len")
          pl.cargs.push("b#{i}.nil") if nn
          pl.cfree.push("spbj_free_strs(&b#{i});")
        when "proc"
          # Proc: pass a global ref to the adapter as ctx, with the trampoline and a release function.
          # The native side calls release exactly once (after the core drops the Proc, or if the call fails before handing it over)
          cc = cb_class(idx, i)
          pl.cbs.push([cc, t.sig])
          pl.kparams.push("#{a}: #{cc}?")
          pl.cparams.push("jobject #{a}")
          pl.kargs.push(nn ? "#{n}?.let { #{cc}(it) }" : "#{cc}(#{n})")
          pl.cdecls.push("jobject g#{i} = NULL;")
          pl.late.push("if (#{a} != NULL && (g#{i} = (*env)->NewGlobalRef(env, #{a})) == NULL) goto done;")
          pl.cargs.push("g#{i} != NULL ? spbj_#{cc} : NULL", "(void *)g#{i}", "g#{i} != NULL ? spbj_release_ref : NULL")
          pl.cfree.push("if (!called && g#{i} != NULL) (*env)->DeleteGlobalRef(env, g#{i});")
        when "obj"
          pl.kparams.push("#{a}: Long")
          pl.cparams.push("jlong #{a}")
          pl.kargs.push(nn ? "#{n}?.spbHandle ?: 0L" : "#{n}.spbHandle")
          pl.cargs.push("(void *)(intptr_t)#{a}")
          pl.fences.push(n)
        when "obj_array"
          pl.kparams.push("#{a}: LongArray?")
          pl.cparams.push("jlongArray #{a}")
          pl.kargs.push(nn ? "#{n}?.let { spbL -> LongArray(spbL.size) { spbL[it].spbHandle } }" : "LongArray(#{n}.size) { #{n}[it].spbHandle }")
          pl.cdecls.push("spbj_nums b#{i} = {0};")
          pl.cpre.push("if (!spbj_get_handles(env, #{a}, &b#{i})) goto done;")
          pl.cargs.push("(void *const *)b#{i}.ptr", "b#{i}.len")
          pl.cargs.push("b#{i}.nil") if nn
          pl.cfree.push("free(b#{i}.ptr);")
          pl.fences.push(n)
        when "str_int_hash", "str_str_hash", "int_int_hash", "int_str_hash", "str_obj_hash", "int_obj_hash"
          kp, vp = hash_parts(t.kind)
          [[kp, "k", "key"], [vp, "v", "value"]].each do |part, sfx, field|
            kt, jt = elem_native(part)
            pl.kparams.push("#{a}#{sfx.upcase}: #{kt}?")
            pl.cparams.push("#{jt} #{a}#{sfx}")
            expr = case part
                   when "str" then "spbEnc(spbE.map { it.#{field} })"
                   when "int" then "LongArray(spbE.size) { spbE[it].#{field} }"
                   else "LongArray(spbE.size) { spbE[it].#{field}.spbHandle }"
                   end
            pl.kargs.push("#{n}#{nn ? "?" : ""}.entries#{nn ? "?" : ""}.toList()#{nn ? "?" : ""}.let { spbE -> #{expr} }")
            b = "b#{i}#{sfx}"
            if part == "str"
              pl.cdecls.push("spbj_strs #{b} = {0};")
              pl.cpre.push("if (!spbj_get_strs(env, #{a}#{sfx}, &#{b})) goto done;")
              pl.cargs.push("(const uint8_t *const *)#{b}.ptrs", "#{b}.lens")
              pl.cfree.push("spbj_free_strs(&#{b});")
            else
              pl.cdecls.push("spbj_nums #{b} = {0};")
              pl.cpre.push("if (!spbj_get_#{part == "obj" ? "handles" : "longs"}(env, #{a}#{sfx}, &#{b})) goto done;")
              pl.cargs.push(part == "obj" ? "(void *const *)#{b}.ptr" : "(const int64_t *)#{b}.ptr")
              pl.cfree.push("free(#{b}.ptr);")
            end
          end
          pl.cargs.push("b#{i}k.len")
          pl.cargs.push("b#{i}k.nil") if nn
          pl.fences.push(n) if vp == "obj"
        else
          raise Error, "#{e.ruby_name}: Kotlin does not support argument type `#{t.rbs}` yet"
        end
      end
      # Block: a global ref held for the duration of the call (the block runs on the calling thread, but a local ref is not used)
      if e.block
        cc = cb_class(idx, "b")
        pl.cbs.push([cc, e.block])
        pl.kparams.push("blk: #{cc}")
        pl.cparams.push("jobject blk")
        pl.kargs.push("spbBlk")
        pl.cdecls.push("jobject gb = NULL;")
        pl.late.push("if ((gb = (*env)->NewGlobalRef(env, blk)) == NULL) goto done;")
        pl.cargs.push("spbj_#{cc}", "(void *)gb")
        pl.cfree.push("if (gb != NULL) (*env)->DeleteGlobalRef(env, gb);")
      end
      pl
    end

    # Return type: [Kotlin external type, JNI C type]
    def self.ret_native(t)
      case t.kind
      when "void" then ["Unit", "void"]
      when "int" then t.nullable ? ["Long?", "jobject"] : ["Long", "jlong"]
      when "float" then t.nullable ? ["Double?", "jobject"] : ["Double", "jdouble"]
      when "bool" then t.nullable ? ["Boolean?", "jobject"] : ["Boolean", "jboolean"]
      when "str" then ["ByteArray" + (t.nullable ? "?" : ""), "jbyteArray"]
      when "int_array" then ["LongArray" + (t.nullable ? "?" : ""), "jlongArray"]
      when "float_array" then ["DoubleArray" + (t.nullable ? "?" : ""), "jdoubleArray"]
      when "str_array" then ["Array<ByteArray>" + (t.nullable ? "?" : ""), "jobjectArray"]
      when "obj", "proc" then ["Long", "jlong"]
      when "obj_array" then ["LongArray" + (t.nullable ? "?" : ""), "jlongArray"]
      else ["Array<Any>" + (t.nullable ? "?" : ""), "jobjectArray"]
      end
    end

    # C: out-param declarations, out-args for the spb function, and statements building the result on success
    def self.ret_c(lib, t)
      decls = []
      args = []
      make = []
      nil_check = t.nullable && !t.obj? && !t.void? && !t.proc?
      case t.kind
      when "void"
        nil
      when "int", "float", "bool"
        ct = { "int" => "int64_t", "float" => "double", "bool" => "uint8_t" }[t.kind]
        decls.push("#{ct} out = 0;")
        args.push("&out")
        if t.nullable
          box = { "int" => "spbj_box_long(env, (jlong)out)", "float" => "spbj_box_double(env, out)", "bool" => "spbj_box_bool(env, out != 0)" }[t.kind]
          make.push("r = #{box};")
        else
          make.push(t.kind == "bool" ? "r = out != 0 ? JNI_TRUE : JNI_FALSE;" : "r = (#{t.kind == "int" ? "jlong" : "jdouble"})out;")
        end
      when "str"
        decls.push("spb_bytes out = {0};")
        args.push("&out")
        make.push("r = spbj_new_bytes(env, out.ptr, out.len);", "spb_#{lib}_free(out.ptr);")
      when "int_array", "float_array", "str_array", "obj_array"
        decls.push("spb_list out = {0};")
        args.push("&out")
        f = { "int_array" => "longs", "float_array" => "doubles", "str_array" => "strs", "obj_array" => "handles" }[t.kind]
        make.push("r = spbj_new_#{f}(env, &out);", "spb_#{lib}_free(out.ptr);")
      when "proc"
        # Id of the returned Proc (0 for nil)
        decls.push("int64_t out = 0;")
        args.push("&out")
        make.push("r = (jlong)out;")
      when "obj"
        decls.push("void *out = NULL;")
        args.push("&out")
        make.push("r = (jlong)(intptr_t)out;")
      else
        kp, vp = hash_parts(t.kind)
        decls.push("spb_list okeys = {0};", "spb_list ovals = {0};")
        args.push("&okeys", "&ovals")
        kf = kp == "str" ? "strs" : "longs"
        vf = { "str" => "strs", "int" => "longs", "obj" => "handles" }[vp]
        make.push("r = spbj_new_pair(env, spbj_new_#{kf}(env, &okeys), spbj_new_#{vf}(env, &ovals));",
                  "spb_#{lib}_free(okeys.ptr);", "spb_#{lib}_free(ovals.ptr);")
      end
      if nil_check
        decls.push("uint8_t out_nil = 0;")
        args.push("&out_nil")
        make = ["if (!out_nil) {"] + make.map { |l| "  " + l } + ["}"]
      end
      [decls, args, make]
    end

    def self.jni_entry(config, lib, e, idx)
      pl = plan(e, idx)
      _kt, jt = ret_native(e.ret)
      decls, oargs, make = ret_c(lib, e.ret)
      # Receiver: the handle for instance methods, the Proc id for proc_call
      recv = []
      recv = ["jlong self_"] if e.role == "method" || e.role == "proc_call"
      recv_arg = []
      recv_arg = ["(void *)(intptr_t)self_"] if e.role == "method"
      recv_arg = ["(int64_t)self_"] if e.role == "proc_call"
      cparams = ["JNIEnv *env", "jclass spbj_cls"] + recv + pl.cparams
      args = recv_arg + pl.cargs + oargs + ["&err"]
      ret_init = jt == "void" ? "" : "  #{jt} r = 0;\n"
      body = ""
      body += ret_init
      body += "  spb_error err = {{0}};\n"
      # called: whether the native function ran (after that, the native side releases Proc refs via the release function)
      body += "  int called = 0;\n"
      (pl.cdecls + decls).each { |d| body += "  " + d + "\n" }
      body += "  (void)spbj_cls;\n  (void)called;\n"
      body += "  if (!spbj_init(env)) goto done;\n" unless pl.cbs.empty?
      pl.cpre.each { |l| body += "  " + l + "\n" }
      pl.late.each { |l| body += "  " + l + "\n" }
      body += "  called = 1;\n"
      body += "  if (#{Names.shim_func(lib, e)}(#{args.join(", ")}) != 0) {\n    spbj_throw(env, &err);\n    goto done;\n  }\n"
      make.each { |l| body += "  " + l + "\n" }
      body += "done:\n"
      pl.cfree.each { |l| body += "  " + l + "\n" }
      body += jt == "void" ? "  return;\n" : "  return r;\n"
      tramps = pl.cbs.map { |cc, bsig| cb_c(cc, bsig, e) }.join
      tramps + "/* #{e.ruby_name}: (#{e.host_params.map { |p| p.ty.rbs }.join(", ")}) -> #{e.ret.rbs} */\n" \
        "JNIEXPORT #{jt} JNICALL #{jni_func(config, "f" + idx.to_s)}(#{cparams.join(", ")}) {\n#{body}}\n"
    end

    # Block/Proc trampoline. ctx is a global ref to the adapter. Packs the arguments, calls the adapter's
    # `call` on a JVM thread (spbj_run) and writes the result to the out-param
    def self.cb_c(cc, bsig, e)
      cps = Generator::Shim.sig_c_params(bsig)
      names = cps.map { |d| Generator::Shim.param_name(d) }
      n = bsig.params.length
      sets = ""
      bsig.params.each_with_index do |t, i|
        sets += case t.kind
                when "int" then "  v[#{i}].j = (jlong)a->a#{i};\n"
                when "float" then "  v[#{i}].d = (jdouble)a->a#{i};\n"
                when "bool" then "  v[#{i}].z = a->a#{i} ? JNI_TRUE : JNI_FALSE;\n"
                when "str" then "  v[#{i}].l = spbj_new_bytes(env, a->a#{i}, a->a#{i}_len);\n"
                # Borrowed handle (the adapter retains and wraps it)
                else "  v[#{i}].j = (jlong)(intptr_t)a->a#{i};\n"
                end
      end
      kind = { "void" => "'v'", "int" => "'i'", "float" => "'f'", "bool" => "'b'", "str" => "'s'" }[bsig.ret.kind]
      out = bsig.ret.kind == "void" ? "NULL" : "a->out"
      what = e.block && cc.end_with?("_b") ? "#{e.ruby_name} block" : "#{e.ruby_name} Proc"
      fields = cps.map { |d| "  #{d};\n" }.join + "  int32_t rc;\n"
      fill = names.map { |nm| "  a.#{nm} = #{nm};\n" }.join
      "/* #{what} */\ntypedef struct {\n#{fields}} spbj_#{cc}_args;\n\n" \
        "static void spbj_#{cc}_run(JNIEnv *env, void *p) {\n" \
        "  spbj_#{cc}_args *a = (spbj_#{cc}_args *)p;\n" \
        "  if ((*env)->PushLocalFrame(env, #{n + 8}) != 0) {\n    (*env)->ExceptionClear(env);\n    a->rc = spbj_cb_fail(a->err, \"spinbind: out of memory\");\n    return;\n  }\n" \
        "  jvalue v[#{n > 0 ? n : 1}];\n  memset(v, 0, sizeof v);\n#{sets}" \
        "  jobject r = NULL;\n" \
        "  if (!(*env)->ExceptionCheck(env)) {\n" \
        "    jobject fn = (jobject)a->ctx;\n" \
        "    jclass c = (*env)->GetObjectClass(env, fn);\n" \
        "    jmethodID m = c == NULL ? NULL : (*env)->GetMethodID(env, c, \"call\", \"#{cb_jni_sig(bsig)}\");\n" \
        "    if (m != NULL) r = (*env)->CallObjectMethodA(env, fn, m, v);\n  }\n" \
        "  a->rc = spbj_cb_finish(env, r, #{kind}, #{out}, a->err);\n" \
        "  (*env)->PopLocalFrame(env, NULL);\n}\n\n" \
        "static int32_t spbj_#{cc}(#{cps.join(", ")}) {\n" \
        "  spbj_#{cc}_args a;\n#{fill}  a.rc = 1;\n" \
        "  if (!spbj_run(spbj_#{cc}_run, &a)) return spbj_cb_fail(err, \"spinbind: could not run the Kotlin function on a JVM thread\");\n" \
        "  return a.rc;\n}\n\n"
    end

    def self.jni_source(config, model)
      lib = config.lib_name
      exc = config.kotlin_package.gsub(".", "/") + "/SpinelException"
      fail = config.kotlin_package.gsub(".", "/") + "/SpbFail"
      body = ""
      natives(model).each_with_index { |e, i| body += "\n" + jni_entry(config, lib, e, i) }
      class_of = ""
      unless model.classes.empty?
        class_of = "\nJNIEXPORT jint JNICALL #{jni_func(config, "classOf")}(JNIEnv *env, jclass c, jlong h) {\n" \
                   "  (void)env; (void)c;\n  return (jint)spb_#{lib}_class_of((void *)(intptr_t)h);\n}\n"
      end
      <<C
/* Generated by spinbind. Do not edit.
   JNI glue called by the Kotlin binding (#{config.kotlin_package}.SpbNative). Converts arguments for
   spb_#{lib}_*, converts results back to Java arrays/boxes, and throws errors as SpinelException. */
#include <jni.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "#{lib}.h"

/* Byte string; nil is Kotlin null */
typedef struct { uint8_t *ptr; size_t len; uint8_t nil; } spbj_buf;
/* Array of numbers or handles (elements are int64_t / double / void *) */
typedef struct { void *ptr; size_t len; uint8_t nil; } spbj_nums;
typedef struct { uint8_t **ptrs; size_t *lens; size_t len; uint8_t nil; } spbj_strs;

static void spbj_oom(JNIEnv *env) {
  if ((*env)->ExceptionCheck(env)) return;
  jclass c = (*env)->FindClass(env, "java/lang/OutOfMemoryError");
  if (c != NULL) (*env)->ThrowNew(env, c, "spinbind: out of memory");
}

/* Never returns NULL for n == 0 */
static void *spbj_alloc(JNIEnv *env, size_t n, size_t size) {
  void *p = calloc(n == 0 ? 1 : n, size);
  if (p == NULL) spbj_oom(env);
  return p;
}

static int spbj_get_bytes(JNIEnv *env, jbyteArray a, spbj_buf *o) {
  o->nil = a == NULL;
  if (a == NULL) return 1;
  jsize n = (*env)->GetArrayLength(env, a);
  o->ptr = (uint8_t *)spbj_alloc(env, (size_t)n + 1, 1);
  if (o->ptr == NULL) return 0;
  (*env)->GetByteArrayRegion(env, a, 0, n, (jbyte *)o->ptr);
  o->len = (size_t)n;
  return !(*env)->ExceptionCheck(env);
}

static int spbj_get_longs(JNIEnv *env, jlongArray a, spbj_nums *o) {
  o->nil = a == NULL;
  if (a == NULL) return 1;
  jsize n = (*env)->GetArrayLength(env, a);
  o->ptr = spbj_alloc(env, (size_t)n, sizeof(int64_t));
  if (o->ptr == NULL) return 0;
  (*env)->GetLongArrayRegion(env, a, 0, n, (jlong *)o->ptr);
  o->len = (size_t)n;
  return !(*env)->ExceptionCheck(env);
}

static int spbj_get_doubles(JNIEnv *env, jdoubleArray a, spbj_nums *o) {
  o->nil = a == NULL;
  if (a == NULL) return 1;
  jsize n = (*env)->GetArrayLength(env, a);
  o->ptr = spbj_alloc(env, (size_t)n, sizeof(double));
  if (o->ptr == NULL) return 0;
  (*env)->GetDoubleArrayRegion(env, a, 0, n, (jdouble *)o->ptr);
  o->len = (size_t)n;
  return !(*env)->ExceptionCheck(env);
}

/* Handles (Long in Kotlin) -> void * array */
static int spbj_get_handles(JNIEnv *env, jlongArray a, spbj_nums *o) {
  o->nil = a == NULL;
  if (a == NULL) return 1;
  jsize n = (*env)->GetArrayLength(env, a);
  jlong *tmp = (jlong *)spbj_alloc(env, (size_t)n, sizeof(jlong));
  if (tmp == NULL) return 0;
  void **hs = (void **)spbj_alloc(env, (size_t)n, sizeof(void *));
  if (hs == NULL) { free(tmp); return 0; }
  (*env)->GetLongArrayRegion(env, a, 0, n, tmp);
  for (jsize i = 0; i < n; i++) hs[i] = (void *)(intptr_t)tmp[i];
  free(tmp);
  o->ptr = hs;
  o->len = (size_t)n;
  return !(*env)->ExceptionCheck(env);
}

static void spbj_free_strs(spbj_strs *s) {
  if (s->ptrs != NULL) {
    for (size_t i = 0; i < s->len; i++) free(s->ptrs[i]);
  }
  free(s->ptrs);
  free(s->lens);
}

/* byte[][] -> string array (each element copied) */
static int spbj_get_strs(JNIEnv *env, jobjectArray a, spbj_strs *o) {
  o->nil = a == NULL;
  if (a == NULL) return 1;
  jsize n = (*env)->GetArrayLength(env, a);
  o->ptrs = (uint8_t **)spbj_alloc(env, (size_t)n, sizeof(uint8_t *));
  o->lens = (size_t *)spbj_alloc(env, (size_t)n, sizeof(size_t));
  if (o->ptrs == NULL || o->lens == NULL) return 0;
  for (jsize i = 0; i < n; i++) {
    jbyteArray b = (jbyteArray)(*env)->GetObjectArrayElement(env, a, i);
    if ((*env)->ExceptionCheck(env)) return 0;
    jsize m = b == NULL ? 0 : (*env)->GetArrayLength(env, b);
    o->ptrs[i] = (uint8_t *)spbj_alloc(env, (size_t)m + 1, 1);
    o->len = (size_t)i + 1;
    if (o->ptrs[i] == NULL) { if (b != NULL) (*env)->DeleteLocalRef(env, b); return 0; }
    if (b != NULL) {
      (*env)->GetByteArrayRegion(env, b, 0, m, (jbyte *)o->ptrs[i]);
      (*env)->DeleteLocalRef(env, b);
    }
    o->lens[i] = (size_t)m;
  }
  o->len = (size_t)n;
  return !(*env)->ExceptionCheck(env);
}

static jbyteArray spbj_new_bytes(JNIEnv *env, const uint8_t *p, size_t n) {
  jbyteArray a = (*env)->NewByteArray(env, (jsize)n);
  if (a != NULL && n > 0) (*env)->SetByteArrayRegion(env, a, 0, (jsize)n, (const jbyte *)p);
  return a;
}

static jlongArray spbj_new_longs(JNIEnv *env, const spb_list *l) {
  jlongArray a = (*env)->NewLongArray(env, (jsize)l->len);
  if (a != NULL && l->len > 0) (*env)->SetLongArrayRegion(env, a, 0, (jsize)l->len, (const jlong *)l->ptr);
  return a;
}

static jdoubleArray spbj_new_doubles(JNIEnv *env, const spb_list *l) {
  jdoubleArray a = (*env)->NewDoubleArray(env, (jsize)l->len);
  if (a != NULL && l->len > 0) (*env)->SetDoubleArrayRegion(env, a, 0, (jsize)l->len, (const jdouble *)l->ptr);
  return a;
}

static jlongArray spbj_new_handles(JNIEnv *env, const spb_list *l) {
  jlongArray a = (*env)->NewLongArray(env, (jsize)l->len);
  if (a == NULL) return NULL;
  void *const *hs = (void *const *)l->ptr;
  for (size_t i = 0; i < l->len; i++) {
    jlong h = (jlong)(intptr_t)hs[i];
    (*env)->SetLongArrayRegion(env, a, (jsize)i, 1, &h);
  }
  return a;
}

static jobjectArray spbj_new_strs(JNIEnv *env, const spb_list *l) {
  jclass bc = (*env)->FindClass(env, "[B");
  if (bc == NULL) return NULL;
  jobjectArray a = (*env)->NewObjectArray(env, (jsize)l->len, bc, NULL);
  if (a == NULL) return NULL;
  const spb_bytes *bs = (const spb_bytes *)l->ptr;
  for (size_t i = 0; i < l->len; i++) {
    jbyteArray b = spbj_new_bytes(env, bs[i].ptr, bs[i].len);
    if (b == NULL) return NULL;
    (*env)->SetObjectArrayElement(env, a, (jsize)i, b);
    (*env)->DeleteLocalRef(env, b);
  }
  return a;
}

/* Hash result: a [keys, values] pair of arrays */
static jobjectArray spbj_new_pair(JNIEnv *env, jobject k, jobject v) {
  if (k == NULL || v == NULL) return NULL;
  jclass oc = (*env)->FindClass(env, "java/lang/Object");
  if (oc == NULL) return NULL;
  jobjectArray a = (*env)->NewObjectArray(env, 2, oc, NULL);
  if (a == NULL) return NULL;
  (*env)->SetObjectArrayElement(env, a, 0, k);
  (*env)->SetObjectArrayElement(env, a, 1, v);
  return a;
}

static jobject spbj_box(JNIEnv *env, const char *cls, const char *sig, jvalue v) {
  jclass c = (*env)->FindClass(env, cls);
  if (c == NULL) return NULL;
  jmethodID m = (*env)->GetStaticMethodID(env, c, "valueOf", sig);
  if (m == NULL) return NULL;
  return (*env)->CallStaticObjectMethodA(env, c, m, &v);
}

static jobject spbj_box_long(JNIEnv *env, jlong x) { jvalue v; v.j = x; return spbj_box(env, "java/lang/Long", "(J)Ljava/lang/Long;", v); }
static jobject spbj_box_double(JNIEnv *env, double x) { jvalue v; v.d = x; return spbj_box(env, "java/lang/Double", "(D)Ljava/lang/Double;", v); }
static jobject spbj_box_bool(JNIEnv *env, int x) { jvalue v; v.z = x ? JNI_TRUE : JNI_FALSE; return spbj_box(env, "java/lang/Boolean", "(Z)Ljava/lang/Boolean;", v); }

/* Throws the Ruby error as SpinelException (frees err) */
static void spbj_throw(JNIEnv *env, spb_error *err) {
  jbyteArray c = spbj_new_bytes(env, err->cls.ptr, err->cls.len);
  jbyteArray m = c == NULL ? NULL : spbj_new_bytes(env, err->msg.ptr, err->msg.len);
  spb_#{lib}_error_free(err);
  if (m == NULL) return;
  jclass ec = (*env)->FindClass(env, "#{exc}");
  if (ec == NULL) return;
  jmethodID init = (*env)->GetMethodID(env, ec, "<init>", "([B[B)V");
  if (init == NULL) return;
  jobject ex = (*env)->NewObject(env, ec, init, c, m);
  if (ex != NULL) (*env)->Throw(env, (jthrowable)ex);
}

/* ---- Blocks and Procs ---- */

static JavaVM *spbj_vm;
/* SpbFail (what an adapter returns on failure) and the unboxing methods. Looked up at the start of a call that
   passes a block/Proc, on a JVM thread: FindClass on a merely attached thread cannot see the app's classes.
   No JNI_OnLoad: it would stay in the static library and clash when two spinbind libraries are linked statically. */
static jclass spbj_fail_cls;
static jfieldID spbj_fail_cls_f, spbj_fail_msg_f;
static jmethodID spbj_long_value, spbj_double_value, spbj_bool_value;
static int spbj_ready;
static pthread_mutex_t spbj_init_mu = PTHREAD_MUTEX_INITIALIZER;

/* Returns 0 with an exception pending on failure */
static int spbj_init(JNIEnv *env) {
  if (__atomic_load_n(&spbj_ready, __ATOMIC_ACQUIRE)) return 1;
  pthread_mutex_lock(&spbj_init_mu);
  if (!spbj_ready) {
    JavaVM *vm = NULL;
    jclass c = NULL, lc = NULL, dc = NULL, bc = NULL;
    if ((*env)->GetJavaVM(env, &vm) == JNI_OK &&
        (c = (*env)->FindClass(env, "#{fail}")) != NULL &&
        (lc = (*env)->FindClass(env, "java/lang/Long")) != NULL &&
        (dc = (*env)->FindClass(env, "java/lang/Double")) != NULL &&
        (bc = (*env)->FindClass(env, "java/lang/Boolean")) != NULL &&
        (spbj_fail_cls_f = (*env)->GetFieldID(env, c, "cls", "[B")) != NULL &&
        (spbj_fail_msg_f = (*env)->GetFieldID(env, c, "msg", "[B")) != NULL &&
        (spbj_long_value = (*env)->GetMethodID(env, lc, "longValue", "()J")) != NULL &&
        (spbj_double_value = (*env)->GetMethodID(env, dc, "doubleValue", "()D")) != NULL &&
        (spbj_bool_value = (*env)->GetMethodID(env, bc, "booleanValue", "()Z")) != NULL &&
        (spbj_fail_cls = (jclass)(*env)->NewGlobalRef(env, c)) != NULL) {
      spbj_vm = vm;
      __atomic_store_n(&spbj_ready, 1, __ATOMIC_RELEASE);
    }
  }
  pthread_mutex_unlock(&spbj_init_mu);
  return spbj_ready;
}

/* Bridge threads (pthreads attached to the JVM as daemons) run calls coming from threads not attached to the JVM.
   Core Threads run as fibers (with their own stacks) on worker threads and cannot attach to the JVM themselves.
   The requesting thread waits for completion. A new bridge thread is started when none is idle, so a Kotlin
   function that calls back into the core, which calls a Proc again, does not deadlock. */
typedef struct spbj_job {
  void (*fn)(JNIEnv *, void *);
  void *arg;
  int done;
  int ran;
  struct spbj_job *next;
} spbj_job;

static pthread_mutex_t spbj_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t spbj_job_cv = PTHREAD_COND_INITIALIZER;
static pthread_cond_t spbj_done_cv = PTHREAD_COND_INITIALIZER;
static spbj_job *spbj_head, *spbj_tail;
static int spbj_idle;

static void *spbj_bridge_main(void *unused) {
  JNIEnv *env = NULL;
  JavaVMAttachArgs aa;
  (void)unused;
  aa.version = JNI_VERSION_1_6;
  aa.name = (char *)"spinbind-jni";
  aa.group = NULL;
#ifdef __ANDROID__
  if ((*spbj_vm)->AttachCurrentThreadAsDaemon(spbj_vm, &env, &aa) != JNI_OK) env = NULL;
#else
  if ((*spbj_vm)->AttachCurrentThreadAsDaemon(spbj_vm, (void **)&env, &aa) != JNI_OK) env = NULL;
#endif
  pthread_mutex_lock(&spbj_mu);
  for (;;) {
    spbj_idle++;
    while (spbj_head == NULL) pthread_cond_wait(&spbj_job_cv, &spbj_mu);
    spbj_idle--;
    spbj_job *j = spbj_head;
    spbj_head = j->next;
    if (spbj_head == NULL) spbj_tail = NULL;
    pthread_mutex_unlock(&spbj_mu);
    /* No env (attach failed): skip; the requester reports the failure */
    if (env != NULL) j->fn(env, j->arg);
    pthread_mutex_lock(&spbj_mu);
    j->ran = env != NULL;
    j->done = 1;
    pthread_cond_broadcast(&spbj_done_cv);
  }
  return NULL;
}

static int spbj_bridge(void (*fn)(JNIEnv *, void *), void *arg) {
  spbj_job j;
  j.fn = fn;
  j.arg = arg;
  j.done = 0;
  j.ran = 0;
  j.next = NULL;
  pthread_mutex_lock(&spbj_mu);
  if (spbj_idle == 0) {
    pthread_t t;
    pthread_attr_t at;
    pthread_attr_init(&at);
    pthread_attr_setdetachstate(&at, PTHREAD_CREATE_DETACHED);
    int rc = pthread_create(&t, &at, spbj_bridge_main, NULL);
    pthread_attr_destroy(&at);
    if (rc != 0) {
      pthread_mutex_unlock(&spbj_mu);
      return 0;
    }
  }
  if (spbj_tail != NULL) spbj_tail->next = &j; else spbj_head = &j;
  spbj_tail = &j;
  pthread_cond_signal(&spbj_job_cv);
  while (!j.done) pthread_cond_wait(&spbj_done_cv, &spbj_mu);
  pthread_mutex_unlock(&spbj_mu);
  return j.ran;
}

/* Runs fn on a JVM thread: inline if this thread is attached (inside a host call), otherwise on a bridge thread.
   Returns 0 if it could not run. */
static int spbj_run(void (*fn)(JNIEnv *, void *), void *arg) {
  JNIEnv *env = NULL;
  if (spbj_vm == NULL) return 0;
  if ((*spbj_vm)->GetEnv(spbj_vm, (void **)&env, JNI_VERSION_1_6) == JNI_OK) {
    fn(env, arg);
    return 1;
  }
  return spbj_bridge(fn, arg);
}

/* UTF-8 allocated with spb_#{lib}_alloc (freed by the native side) */
static spb_bytes spbj_alloc_bytes(const uint8_t *p, size_t n) {
  spb_bytes b = {0};
  b.ptr = (uint8_t *)spb_#{lib}_alloc(n + 1);
  if (b.ptr == NULL) return b;
  if (n > 0) memcpy(b.ptr, p, n);
  b.ptr[n] = 0;
  b.len = n;
  return b;
}

static int32_t spbj_cb_fail(spb_error *err, const char *msg) {
  err->cls = spbj_alloc_bytes((const uint8_t *)"RuntimeError", 12);
  err->msg = spbj_alloc_bytes((const uint8_t *)msg, strlen(msg));
  return 1;
}

/* Copies byte[] into spb_#{lib}_alloc memory (null becomes an empty string) */
static spb_bytes spbj_take_bytes(JNIEnv *env, jbyteArray a) {
  spb_bytes b = {0};
  jsize n = a == NULL ? 0 : (*env)->GetArrayLength(env, a);
  b.ptr = (uint8_t *)spb_#{lib}_alloc((size_t)n + 1);
  if (b.ptr == NULL) return b;
  if (n > 0) (*env)->GetByteArrayRegion(env, a, 0, n, (jbyte *)b.ptr);
  b.ptr[n] = 0;
  b.len = (size_t)n;
  return b;
}

/* Writes the adapter's result to out (kind: v = none, i / f / b / s = Integer / Float / bool / String).
   SpbFail becomes a Ruby exception. */
static int32_t spbj_cb_finish(JNIEnv *env, jobject r, int kind, void *out, spb_error *err) {
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionClear(env);
    return spbj_cb_fail(err, "spinbind: a JNI call failed while calling the Kotlin function");
  }
  if (r != NULL && (*env)->IsInstanceOf(env, r, spbj_fail_cls)) {
    err->cls = spbj_take_bytes(env, (jbyteArray)(*env)->GetObjectField(env, r, spbj_fail_cls_f));
    err->msg = spbj_take_bytes(env, (jbyteArray)(*env)->GetObjectField(env, r, spbj_fail_msg_f));
    return 1;
  }
  if (kind == 'v') return 0;
  if (r == NULL) return spbj_cb_fail(err, "spinbind: the Kotlin function returned null");
  switch (kind) {
    case 'i': *(int64_t *)out = (int64_t)(*env)->CallLongMethod(env, r, spbj_long_value); break;
    case 'f': *(double *)out = (double)(*env)->CallDoubleMethod(env, r, spbj_double_value); break;
    case 'b': *(uint8_t *)out = (*env)->CallBooleanMethod(env, r, spbj_bool_value) ? 1 : 0; break;
    default: *(spb_bytes *)out = spbj_take_bytes(env, (jbyteArray)r); break;
  }
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionClear(env);
    return spbj_cb_fail(err, "spinbind: could not read the value the Kotlin function returned");
  }
  return 0;
}

/* Releases a Proc ctx (global ref to the adapter). May be called from any thread. */
static void spbj_release_ref_run(JNIEnv *env, void *ctx) {
  (*env)->DeleteGlobalRef(env, (jobject)ctx);
}

static void spbj_release_ref(void *ctx) {
  spbj_run(spbj_release_ref_run, ctx);
}

JNIEXPORT void JNICALL #{jni_func(config, "release")}(JNIEnv *env, jclass c, jlong h) {
  (void)env; (void)c;
  spb_#{lib}_release((void *)(intptr_t)h);
}

JNIEXPORT void JNICALL #{jni_func(config, "retain")}(JNIEnv *env, jclass c, jlong h) {
  (void)env; (void)c;
  spb_#{lib}_retain((void *)(intptr_t)h);
}
#{class_of}#{body}
C
    end

    # ---- Kotlin sources ----

    def self.generate(config, model)
      lib = config.lib_name
      dir = File.join(config.out_dir, "kotlin")
      src = File.join(dir, "src", config.kotlin_package.gsub(".", "/"))
      Util.mkdir_p(src)
      # Remove previously generated .kt files so stale modules/classes are not compiled
      Dir.children(src).each do |f|
        path = File.join(src, f)
        File.delete(path) if File.file?(path) && f.end_with?(".kt")
      end
      File.write(File.join(src, "Runtime.kt"), runtime_kt(config, model))
      mods = []
      model.functions.each { |e| mods.push(e.mod) unless mods.include?(e.mod) }
      mods.each do |m|
        File.write(File.join(src, m + ".kt"), module_kt(config, model, m, model.functions.select { |e| e.mod == m }))
      end
      model.classes.each do |c|
        File.write(File.join(src, c + ".kt"), class_kt(config, model, c))
      end
      cbs = callbacks_kt(config, model)
      File.write(File.join(src, "Callbacks.kt"), cbs) unless cbs == ""
      procs = model.entries.select { |e| e.ret.proc? }
      File.write(File.join(src, "Procs.kt"), procs_kt(config, model, procs)) unless procs.empty?
      jni_libs(config, dir)
      dir
    end

    # Copy Android libraries to jniLibs/<ABI>/ (ready to add to the app's jniLibs)
    def self.jni_libs(config, dir)
      jl = File.join(dir, "jniLibs")
      Util.run("rm -rf " + Util.shq(jl), true)
      ANDROID_ABIS.each do |rid, abi|
        so = File.join(config.out_dir, "native", rid, "lib" + config.lib_name + ".so")
        next unless File.exist?(so)
        Util.mkdir_p(File.join(jl, abi))
        raise Error, "failed to copy #{so} into jniLibs" unless Util.run("cp " + Util.shq(so) + " " + Util.shq(File.join(jl, abi)), true)
      end
    end

    def self.header(config)
      "// Generated by spinbind. Do not edit.\n@file:Suppress(\"UNCHECKED_CAST\", \"unused\", \"RedundantVisibilityModifier\")\n\npackage #{config.kotlin_package}\n"
    end

    def self.runtime_kt(config, model)
      lib = config.lib_name
      natives = ""
      natives(model).each_with_index do |e, i|
        pl = plan(e, i)
        kt, _jt = ret_native(e.ret)
        ps = (e.role == "method" || e.role == "proc_call" ? ["self_: Long"] : []) + pl.kparams
        natives += "    @JvmStatic external fun f#{i}(#{ps.join(", ")}): #{kt}\n"
      end
      class_of = model.classes.empty? ? "" : "    @JvmStatic external fun classOf(h: Long): Int\n"
      header(config) + <<KT

import java.lang.ref.Cleaner
import java.util.concurrent.atomic.AtomicBoolean

/** An exception raised in Ruby */
public class SpinelException(
    /** Exception class name (e.g. ArgumentError) */
    public val className: String,
    /** Exception message */
    public override val message: String,
) : RuntimeException("$className: $message") {
    // Built by the JNI glue from the UTF-8 class name and message
    internal constructor(cls: ByteArray, msg: ByteArray) : this(cls.decodeToString(), msg.decodeToString())
}

/** Functions of the native library (lib#{lib}), implemented by the JNI glue */
internal object SpbNative {
    init {
        System.loadLibrary("#{lib}")
    }

    @JvmStatic external fun release(h: Long)
    @JvmStatic external fun retain(h: Long)
#{class_of}#{natives}}

/** Marker that distinguishes the wrap-a-handle constructor from the public `new` constructor */
public class SpbMark internal constructor() {
    internal companion object {
        val mark = SpbMark()
    }
}

internal object SpbRuntime {
    val cleaner: Cleaner = Cleaner.create()
}

/** Releases a handle (or returned Proc id) exactly once; called from both the Cleaner and close() */
internal class SpbCell(val handle: Long, private val rel: (Long) -> Unit) : Runnable {
    private val done = AtomicBoolean(false)

    val closed: Boolean get() = done.get()

    override fun run() {
        if (done.compareAndSet(false, true)) {
            try {
                rel(handle)
            } catch (e: SpinelException) {
                // Nowhere to throw on the Cleaner thread
            }
        }
    }
}

/** Something thrown by a function passed as a block/Proc; the glue turns it into a Ruby exception (cls / msg) */
internal class SpbFail(@JvmField val cls: ByteArray, @JvmField val msg: ByteArray) {
    companion object {
        fun of(e: Throwable): SpbFail =
            if (e is SpinelException) {
                SpbFail(e.className.encodeToByteArray(), e.message.encodeToByteArray())
            } else {
                SpbFail("RuntimeError".encodeToByteArray(), (e.javaClass.name + ": " + (e.message ?: "")).encodeToByteArray())
            }
    }
}

/** Adds a reference to a borrowed handle (released by the wrapping object's Cleaner) */
internal fun spbRetained(h: Long): Long {
    SpbNative.retain(h)
    return h
}

/** Invalid UTF-8 raises EncodingError instead of being replaced */
internal fun spbStr(b: ByteArray, what: String = "returned from Ruby"): String =
    try {
        b.decodeToString(throwOnInvalidSequence = true)
    } catch (e: CharacterCodingException) {
        throw SpinelException("EncodingError", "spinbind: string $what is not valid UTF-8")
    }

internal fun spbStrs(a: Array<ByteArray>): List<String> = a.map { spbStr(it) }

internal fun spbEnc(xs: Collection<String>): Array<ByteArray> = xs.map { it.encodeToByteArray() }.toTypedArray()

internal fun <K, V> spbMap(ks: List<K>, vs: List<V>): Map<K, V> {
    val m = LinkedHashMap<K, V>(ks.size)
    for (i in ks.indices) m[ks[i]] = vs[i]
    return m
}
KT
    end

    # Block/Proc adapters. The glue calls `call` over JNI; it returns the result (Long / Double / Boolean /
    # UTF-8 ByteArray, or null for no value) or wraps whatever was thrown in SpbFail. Block adapters also keep
    # the original throwable so the Kotlin caller can rethrow it when the call fails.
    def self.callbacks_kt(config, model)
      body = ""
      natives(model).each_with_index do |e, idx|
        plan(e, idx).cbs.each do |cc, bsig|
          block = cc.end_with?("_b")
          what = block ? "passed to the block" : "passed to the Proc"
          ps = []
          args = []
          bsig.params.each_with_index do |t, i|
            ps.push("a#{i}: #{cb_native_type(t)}")
            args.push(case t.kind
                      when "int", "float", "bool" then "a#{i}"
                      when "str" then "spbStr(a#{i}, \"#{what}\")"
                      else "spbWrap#{t.cls}(spbRetained(a#{i}))"
                      end)
          end
          call = "f(#{args.join(", ")})"
          res = case bsig.ret.kind
                when "void" then "#{call}\n            null"
                when "str" then "#{call}.encodeToByteArray()"
                else call
                end
          thrown = block ? "    @Volatile @JvmField var thrown: Throwable? = null\n\n" : ""
          keep = block ? "            if (thrown == null) thrown = e\n" : ""
          kind = block ? "block" : "Proc"
          body += <<KT

/** `#{e.ruby_name}` #{kind} (`#{fn_type(bsig)}`) */
internal class #{cc}(private val f: #{fn_type(bsig)}) {
#{thrown}    fun call(#{ps.join(", ")}): Any? =
        try {
            #{res}
        } catch (e: Throwable) {
#{keep}            SpbFail.of(e)
        }
}
KT
        end
      end
      body == "" ? "" : header(config) + body
    end

    def self.procs_kt(config, model, entries)
      body = ""
      entries.each do |e|
        name = Names.proc_struct(e)
        c = model.proc_fn(e, "proc_call")
        d = model.proc_fn(e, "proc_drop")
        di = natives(model).index(d)
        t = e.ret
        rbs = t.nullable ? t.rbs[1, t.rbs.length - 3] : t.rbs
        body += <<KT

/** Proc returned by `#{e.ruby_name}` (`#{rbs}`). Call it like a function (invoke). Released on GC or close(), making it collectable by the core GC again */
public class #{name} internal constructor(spbH: Long) : AutoCloseable {
    private val spbCell = SpbCell(spbH) { SpbNative.f#{di}(it) }
    private val spbCleanable = SpbRuntime.cleaner.register(this, spbCell)

    internal val spbId: Long
        get() {
            check(!spbCell.closed) { "spinbind: #{name} was already closed" }
            return spbCell.handle
        }

    /** Releases the Proc now; it cannot be called afterwards */
    public override fun close() {
        spbCleanable.clean()
    }

#{func_kt(config, model, c)}}
KT
      end
      header(config) + "\nimport java.lang.ref.Reference\n" + body
    end

    def self.module_kt(config, model, mod, entries)
      body = entries.map { |e| func_kt(config, model, e) }.join("\n")
      header(config) + <<KT

import java.lang.ref.Reference

/** Ruby module `#{mod}` */
public object #{mod} {
#{body.chomp}
}
KT
    end

    # Public class. The root class owns the handle and releases it via a Cleaner; Ruby inheritance maps to Kotlin inheritance
    def self.class_kt(config, model, cls)
      parent = model.parent(cls)
      body = ""
      cbody = ""
      model.members(cls).each do |e|
        next if e.role == "method" && model.inherited_member?(cls, e.rmeth)
        if e.role == "cmethod"
          cbody += "\n" + indent(func_kt(config, model, e))
        elsif e.role == "ctor"
          # new: a public constructor plus a companion function creating the handle (the companion is shared with class methods)
          ctor, mk = ctor_kt(config, model, e)
          body += "\n" + ctor
          cbody += "\n" + indent(mk)
        else
          body += "\n" + func_kt(config, model, e)
        end
      end
      open = model.subclasses?(cls) ? "open " : ""
      kids = model.self_and_descendants(cls).select { |c| c != cls }
      wrap = if kids.empty?
               "internal fun spbWrap#{cls}(h: Long): #{cls} = #{cls}(h, SpbMark.mark)\n"
             else
               cases = kids.map { |k| "    #{model.class_index(k)} -> #{k}(h, SpbMark.mark)\n" }.join
               "internal fun spbWrap#{cls}(h: Long): #{cls} = when (SpbNative.classOf(h)) {\n#{cases}    else -> #{cls}(h, SpbMark.mark)\n}\n"
             end
      head = if parent == ""
               <<KT
/**
 * Reference to an instance of Ruby class `#{cls}`. The Ruby reference is released on GC or close()
 */
public #{open}class #{cls} internal constructor(spbH: Long, @Suppress("UNUSED_PARAMETER") spbMark: SpbMark) : AutoCloseable {
    private val spbCell = SpbCell(spbH, SpbNative::release)
    private val spbCleanable = SpbRuntime.cleaner.register(this, spbCell)

    internal val spbHandle: Long
        get() {
            check(!spbCell.closed) { "spinbind: #{cls} was already closed" }
            return spbCell.handle
        }

    /** Releases the Ruby reference now; this object is unusable afterwards */
    public override fun close() {
        spbCleanable.clean()
    }

    /** Whether both refer to the same Ruby object (Ruby `equal?`) */
    public fun sameObject(other: #{cls}): Boolean = spbHandle == other.spbHandle
KT
             else
               <<KT
/** Reference to an instance of Ruby class `#{cls}` (subclass of `#{parent}`) */
public #{open}class #{cls} internal constructor(spbH: Long, spbMark: SpbMark) : #{parent}(spbH, spbMark) {
KT
             end
      comp = cbody == "" ? "" : "\n    public companion object {#{cbody.chomp}\n    }\n"
      header(config) + "\nimport java.lang.ref.Reference\n\n" + head + body + comp + "}\n\n" + wrap
    end

    def self.indent(s)
      s.split("\n").map { |l| l == "" ? l : "    " + l }.join("\n") + "\n"
    end

    # new: the public constructor (creates a handle and passes it to the wrapping constructor) and the handle-creating function
    def self.ctor_kt(config, model, e)
      sig = e.host_params.map { |p| "#{param_name(p)}: #{kt_type(p.ty)}" }
      names = e.host_params.map { |p| param_name(p) }
      rbs = "(#{e.host_params.map { |p| p.ty.rbs }.join(", ")}) -> #{e.ret.rbs}"
      doc = "    /**\n     * `#{e.ruby_name}`: `#{rbs}`\n     * @throws SpinelException if Ruby raises an exception\n     */\n"
      [doc + "    public constructor(#{sig.join(", ")}) : this(spbNew(#{names.join(", ")}), SpbMark.mark)\n", func_kt(config, model, e)]
    end

    def self.func_kt(config, model, e)
      idx = natives(model).index(e)
      pl = plan(e, idx)
      sig = e.host_params.map { |p| "#{param_name(p)}: #{kt_type(p.ty)}" }
      bn = ""
      if e.block
        bn = e.host_params.any? { |p| param_name(p) == "block" } ? "spbBlock" : "block"
        sig.push("#{bn}: #{fn_type(e.block)}")
      end
      recv = []
      recv = ["spbHandle"] if e.role == "method"
      recv = ["spbId"] if e.role == "proc_call"
      call = "SpbNative.f#{idx}(#{(recv + pl.kargs).join(", ")})"
      r = e.ret
      conv = case r.kind
             when "void", "int", "float", "bool" then nil
             when "str" then r.nullable ? "spbR?.let { spbStr(it) }" : "spbStr(spbR)"
             when "int_array", "float_array" then r.nullable ? "spbR?.toList()" : "spbR.toList()"
             when "str_array" then r.nullable ? "spbR?.let { spbStrs(it) }" : "spbStrs(spbR)"
             when "proc"
               # Wrap the returned Proc id (0 for nil) in its releasing class
               r.nullable ? "if (spbR == 0L) null else #{Names.proc_struct(e)}(spbR)" : "#{Names.proc_struct(e)}(spbR)"
             when "obj"
               if e.role == "ctor"
                 nil
               elsif r.nullable
                 "if (spbR == 0L) null else spbWrap#{r.cls}(spbR)"
               else
                 "spbWrap#{r.cls}(spbR)"
               end
             when "obj_array" then r.nullable ? "spbR?.map { spbWrap#{r.cls}(it) }" : "spbR.map { spbWrap#{r.cls}(it) }"
             else
               kp, vp = hash_parts(r.kind)
               keys = kp == "str" ? "spbStrs(it[0] as Array<ByteArray>)" : "(it[0] as LongArray).toList()"
               vals = case vp
                      when "str" then "spbStrs(it[1] as Array<ByteArray>)"
                      when "int" then "(it[1] as LongArray).toList()"
                      else "(it[1] as LongArray).map { h -> spbWrap#{r.cls}(h) }"
                      end
               # Wrap values first so they are released by the Cleaner even if key UTF-8 validation throws
               "spbR#{r.nullable ? "?" : ""}.let { val spbV = #{vals}; spbMap(#{keys}, spbV) }"
             end
      fences = pl.fences.map { |n| e.host_params.any? { |p| param_name(p) == n && p.ty.nullable } ? "#{n}?.let { Reference.reachabilityFence(it) }" : "Reference.reachabilityFence(#{n})" }
      fences.unshift("Reference.reachabilityFence(this)") if e.role == "method" || e.role == "proc_call"
      lines = []
      # Block: wrap in the adapter; if the call fails and the block threw, rethrow the original throwable
      lines.push("val spbBlk = #{cb_class(idx, "b")}(#{bn})") if e.block
      if fences.empty? && !e.block
        if conv.nil?
          lines.push(r.void? ? call : "return #{call}")
        else
          lines.push("val spbR = #{call}", "return #{conv}")
        end
      else
        lines.push((r.void? ? "" : "val spbR = ") + "try {", "    #{call}")
        lines.push("} catch (e: SpinelException) {", "    throw spbBlk.thrown ?: e") if e.block
        unless fences.empty?
          lines.push("} finally {")
          fences.each { |f| lines.push("    " + f) }
        end
        lines.push("}")
        lines.push("return #{conv.nil? ? "spbR" : conv}") unless r.void?
      end
      rbs = "(#{e.host_params.map { |p| p.ty.rbs }.join(", ")}) -> #{r.rbs}"
      code = lines.map { |l| "        " + l }.join("\n") + "\n    }\n"
      if e.role == "ctor"
        # new: private handle-creating function called by the constructor
        return "    private fun spbNew(#{sig.join(", ")}): Long {\n" + code
      end
      rtype = ""
      unless r.void?
        rtype = ": " + (r.proc? ? Names.proc_struct(e) + (r.nullable ? "?" : "") : kt_type(r))
      end
      if e.role == "proc_call"
        return "    /**\n     * Calls the Proc: `#{rbs}`\n     * @throws SpinelException if Ruby raises an exception\n     */\n" \
               "    public operator fun invoke(#{sig.join(", ")})#{rtype} {\n" + code
      end
      doc = "    /**\n     * `#{e.ruby_name}`: `#{rbs}`\n     * @throws SpinelException if Ruby raises an exception\n     */\n"
      name = func_name(e.role == "fn" ? e.meth : e.rmeth)
      jvm = e.role == "method" ? "" : "    @JvmStatic\n"
      doc + jvm + "    public fun #{name}(#{sig.join(", ")})#{rtype} {\n" + code
    end
  end
end
