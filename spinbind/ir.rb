# Intermediate representation: the contract header (C types) matched against inline RBS (Ruby types).
# The generators see only this.
module Spinbind
  # Type of a value crossing the boundary.
  #   kind: "int" "float" "bool" "str" "void"
  #         "int_array" "float_array" "str_array" "obj_array"
  #         "str_int_hash" "str_str_hash" "int_int_hash" "int_str_hash" "str_obj_hash" "int_obj_hash"
  #   nullable: may be nil (RBS `T?`)
  #   rbs:      original RBS text
  #   ctype:    C type in the contract header
  #   cls:      class name when kind is "obj" (exported class instance), "obj_array", "str_obj_hash" or "int_obj_hash"
  #   sig:      BlockSig when kind is "proc" (a Proc the core stores and calls later, `^(Integer) -> void`)
  class Ty
    attr_reader :kind, :nullable, :rbs, :ctype, :cls, :sig

    def initialize(kind, nullable, rbs, ctype, cls = "", sig = nil)
      @kind = kind
      @nullable = nullable
      @rbs = rbs
      @ctype = ctype
      @cls = cls
      @sig = sig
    end

    def proc?
      @kind == "proc"
    end

    def obj?
      @kind == "obj"
    end

    def array?
      @kind.end_with?("_array")
    end

    def hash?
      @kind.end_with?("_hash")
    end

    def void?
      @kind == "void"
    end
  end

  class Param
    attr_reader :name, :ty

    def initialize(name, ty)
      @name = name
      @ty = ty
    end
  end

  # Block type. params: Ty of each block param; ret: Ty of the block's return value.
  class BlockSig
    attr_reader :params, :ret

    def initialize(params, ret)
      @params = params
      @ret = ret
    end
  end

  # One exported method.
  #   mod / meth: Ruby module and method name ("Hoge", "valid?")
  #   c_func:     function name in the contract header ("sp_Hoge_s_valid_p")
  #   location:   where the RBS annotation is ("hoge.rb:12")
  #   role:       "fn" / "ctor" / "method" / "cmethod" / "proc_call" / "proc_drop"
  #   cls, rmeth: original class and method name for class roles.
  #               For "method", params[0] is the receiver (self_).
  #   block:      BlockSig if it takes a block; the last two params are the host function pointer
  #               and state added by the facade.
  class Entry
    attr_reader :mod, :meth, :c_func, :params, :ret, :location, :role, :cls, :rmeth, :block

    # For "proc_call" / "proc_drop" (call / release a Proc returned by a method): the role of that method.
    attr_accessor :proc_of

    def initialize(mod, meth, c_func, params, ret, location, role = "fn", cls = "", rmeth = "", block = nil)
      @mod = mod
      @meth = meth
      @c_func = c_func
      @params = params
      @ret = ret
      @location = location
      @role = role
      @cls = cls
      @rmeth = rmeth == "" ? meth : rmeth
      @block = block
    end

    # Ruby-side name for messages, e.g. "Hoge.add", "TodoList#add".
    def ruby_name
      return @cls + ".new" if @role == "ctor"
      return @cls + "#" + @rmeth if @role == "method"
      return @cls + "." + @rmeth if @role == "cmethod"
      if @role == "proc_call" || @role == "proc_drop"
        return (@role == "proc_call" ? "call of the Proc returned by " : "release of the Proc returned by ") + @cls + (@proc_of == "method" ? "#" : ".") + @rmeth
      end
      @mod + "." + @meth
    end

    def proc_fn?
      @role == "proc_call" || @role == "proc_drop"
    end

    # Params visible to the host (excludes the receiver and the block's function pointer / state).
    def host_params
      # For proc_call, params[0] is the Proc handle.
      ps = @role == "method" || @role == "proc_call" ? @params[1, @params.length - 1] : @params
      ps = ps[0, ps.length - 2] if @block
      ps
    end

    # The function's own params (receiver included, block pointer / state excluded).
    def own_params
      @block ? @params[0, @params.length - 2] : @params
    end
  end

  # Everything to generate.
  class Model
    attr_reader :init_func, :try_func, :entries, :classes
    # Exported class -> nearest exported ancestor ("" if none).
    attr_accessor :parents

    def initialize(init_func, try_func, entries, classes = [])
      @init_func = init_func
      @try_func = try_func
      @entries = entries
      @classes = classes
      @parents = {}
    end

    def parent(cls)
      p = @parents[cls]
      p.nil? ? "" : p
    end

    # Exported ancestors, nearest first.
    def ancestors(cls)
      out = []
      p = parent(cls)
      while p != ""
        out.push(p)
        p = parent(p)
      end
      out
    end

    # Whether cls has exported descendants.
    def subclasses?(cls)
      @classes.any? { |c| ancestors(c).include?(cls) }
    end

    # cls and its exported descendants (descendants first).
    def self_and_descendants(cls)
      class_order.select { |c| c == cls || ancestors(c).include?(cls) }
    end

    # Exported classes, deepest first; spb_<lib>_class_of numbers follow this order.
    def class_order
      depth = {}
      max = 0
      @classes.each do |c|
        depth[c] = ancestors(c).length
        max = depth[c] if depth[c] > max
      end
      out = []
      d = max
      while d >= 0
        @classes.each { |c| out.push(c) if depth[c] == d }
        d -= 1
      end
      out
    end

    def class_index(cls)
      class_order.index(cls)
    end

    # Whether an exported ancestor exports the same instance method (hosts then inherit it).
    def inherited_member?(cls, rmeth)
      ancestors(cls).any? { |a| members(a).any? { |e| e.role == "method" && e.rmeth == rmeth } }
    end

    def functions
      @entries.select { |e| e.role == "fn" }
    end

    # Entries of class cls (new, instance and class methods), excluding Proc helpers.
    def members(cls)
      @entries.select { |e| e.role != "fn" && !e.proc_fn? && e.cls == cls }
    end

    # For a Proc-returning method e: the functions that call ("proc_call") and release ("proc_drop") that Proc.
    def proc_fn(e, role)
      @entries.find { |x| x.role == role && x.cls == (e.role == "fn" ? e.mod : e.cls) && x.rmeth == e.rmeth && x.proc_of == e.role }
    end

    # Human-readable IR dump.
    def dump
      out = "init: #{@init_func}\ntry:  #{@try_func}\n"
      @entries.each do |e|
        out += "\n#{e.ruby_name}  (#{e.c_func}, #{e.location})\n"
        e.params.each do |p|
          out += "  #{p.name}: #{p.ty.rbs}  [#{p.ty.kind}#{p.ty.nullable ? ", nullable" : ""}; #{p.ty.ctype}]\n"
        end
        out += "  -> #{e.ret.rbs}  [#{e.ret.kind}#{e.ret.nullable ? ", nullable" : ""}; #{e.ret.ctype}]\n"
      end
      out
    end
  end
end
