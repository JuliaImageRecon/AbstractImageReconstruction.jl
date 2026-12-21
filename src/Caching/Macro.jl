"""
    @cached scope [maxsize=1] [name=:name] [key=expr] function (params::MyParameters)(::Type{<:MyAlgorithm}, inputs...)
      ...
    end
    @cached scope [maxsize=1] [name=:name] [key=expr] f(args...; kwargs...)

Cache the results of a step or of a call. The first form defines a method of a callable parameter (long or short form,
with `where` clauses, type parameters, default arguments, keyword arguments and `return`); its result is cached for
each combination of the parameters, the algorithm type and the inputs. The second form calls `f` once per
combination of the function and its arguments, including keyword arguments.

# Scopes

- `:algorithm`: the cache lives in the algorithm and is shared by its runs. Allowed on steps that take the algorithm
  instance or its type, and on calls.
- `:shared`: the cache lives in the store given to [`withcaches`](@ref) around the construction of the algorithm and
  is shared by all algorithms constructed with that store (for example, all algorithms built from one plan and its
  copies). An algorithm constructed without such a store keeps these results in its `:algorithm` store. Allowed on
  steps that take the algorithm type (`::Type{<:MyAlgorithm}`) and on calls.

Results are cached in a run of an algorithm ([`reconstruct`](@ref) and `lock(f, algo)`), in
[`initstate`](@ref AbstractImageReconstruction.initstate) during the construction of an algorithm and in
[`withinternals`](@ref AbstractImageReconstruction.withinternals), including tasks spawned in them. A run of an
algorithm within the run of another uses the stores of the inner algorithm. Outside of these, the step or call computes
its result without caching.

# Options

- `maxsize`: number of results kept, the least recently used is dropped first. Default 1. The declaration that
  creates the cache in a store sets its size; other declarations with the same name do not change it.
  [`cachesize!`](@ref) overrides it.
- `name`: name of the cache. Default: the parameter type without type parameters for steps, the function name for
  calls. Steps and calls with the same name whose caches live in the same store share a cache. An algorithm
  constructed without a shared store keeps its `:shared` caches in its `:algorithm` store, so there `:shared` and
  `:algorithm` caches of one name are one cache.
- `key`: an expression of the arguments that replaces the whole default key, for example `key = (params, freqs)`.

# Keys

The default key of a step consists of the parameters, `algorithmtype` of the algorithm and all inputs; the key of a
call of the function and all arguments. Keys are compared with `isequal`. Each value enters the key by the first of:

1. Its origin: a mutable array that a cache of the same store computed, also inside tuples, named tuples, struct
   fields and immutable arrays such as `SparseMatrixCSC` or `Transpose` of a result up to a depth of 3, enters with the
   key of that result. The array itself is not read. A copy or other derived array has no origin. An input array that a result returns keeps its own key entry and gets no origin.
   Arrays computed after
   [`empty!`](@ref Base.empty!(::Union{CacheStore, AbstractImageReconstructionAlgorithm}, ::Symbol)) or
   [`emptycaches!`](@ref) of their store have new origins. Origins of `:algorithm` caches are used only within the
   same algorithm, origins of `:shared` caches in all caches of the run.
2. [`cachekey`](@ref AbstractImageReconstruction.cachekey) of the value, defined by packages.
3. Defaults: numbers, strings, symbols, types, `nothing`, `missing` and named functions by value; tuples, named
   tuples, immutable structs and arrays, closures and parameters by their type and fields; algorithms by their type
   and visible fields; mutable arrays of bits types up to 1 MiB by element type, size and a SHA-256 digest; other arrays up to 1 MiB by
   element type, size and their elements. Larger arrays and other mutable values throw an `ArgumentError` that names
   the cache and the argument. [`byidentity`](@ref) and [`bycontents`](@ref) select the identity or the full contents
   of a value instead.

The key of a step also contains a version of its method: a step redefined, for example with Revise, computes again.
The key of a call contains the function, not its methods: after a redefinition, [`emptycaches!`](@ref) drops the
results computed before.

# Guarantees

Caches are safe to use from several tasks: tasks that need the same key compute it once, the others wait for the
result. A full cache drops its least recently used result before it computes a new one. If the computation throws,
nothing is stored and the error reaches the caller. Results are not copied: changing a cached result in place changes
it for all later uses. A computed result logs a `@debug` message with the cache name and scope.

A computation that needs its own key in the same task throws an `ArgumentError`. A task spawned inside a computation
that waits for the key its parent is computing deadlocks: this is not detected.

# Examples

```julia
@cached :shared maxsize=3 function (params::WeightingParams)(::Type{<:MyAlgorithm}, freqs)
  ...
end

function AbstractImageReconstruction.perform(algo::MyAlgorithm, data)
  S, grid = @cached :shared maxsize=3 loadmatrix(algo.sf, algo.freqs)
  ...
end
```
"""
macro cached(args...)
  return esc(expandcached(__module__, args))
end

function expandcached(mod::Module, args)
  if length(args) < 2
    throw(ArgumentError("@cached expects a scope (:algorithm or :shared), options and a method definition or a call"))
  end
  scopeexpr = args[1]
  scope = scopeexpr isa QuoteNode ? scopeexpr.value : nothing
  if !(scope in (:algorithm, :shared))
    throw(ArgumentError("@cached expects the scope :algorithm or :shared as first argument, got `$scopeexpr`"))
  end
  options = parsecachedoptions(args[2:end-1])
  target = args[end]
  if ismethoddefinition(target)
    return expandmethod(scope, options, target)
  elseif Meta.isexpr(target, :call)
    return expandcall(scope, options, target)
  end
  throw(ArgumentError("@cached expects a method definition of a callable parameter or a function call, got " *
                      "`$target`"))
end

function parsecachedoptions(options)
  maxsize = 1
  name = nothing
  key = nothing
  for option in options
    if !(Meta.isexpr(option, :(=)) && option.args[1] isa Symbol)
      throw(ArgumentError("@cached options are of the form `maxsize=3`, `name=:name` or `key=expr`, got `$option`"))
    end
    optionname, value = option.args
    if optionname === :maxsize
      if !(value isa Integer && value >= 0)
        throw(ArgumentError("@cached option `maxsize` must be a nonnegative integer literal, got `$value`"))
      end
      maxsize = Int(value)
    elseif optionname === :name
      if value isa QuoteNode && value.value isa Symbol
        name = value.value
      elseif value isa String
        name = Symbol(value)
      else
        throw(ArgumentError("@cached option `name` must be a symbol literal like `name=:operator`, got `$value`"))
      end
    elseif optionname === :key
      key = value
    else
      throw(ArgumentError("unknown @cached option `$optionname`; options are `maxsize`, `name` and `key`"))
    end
  end
  return (; maxsize, name, key)
end

# The call in a signature, below `where` clauses and a return type
function signaturecall(sig)
  while Meta.isexpr(sig, :where) || Meta.isexpr(sig, :(::))
    sig = sig.args[1]
  end
  return Meta.isexpr(sig, :call) ? sig : nothing
end

function ismethoddefinition(ex)
  Meta.isexpr(ex, :function) && length(ex.args) == 2 && return true
  return Meta.isexpr(ex, :(=)) && !isnothing(signaturecall(ex.args[1]))
end

# Name of a type expression without type parameters and module
function typebasename(T)
  Meta.isexpr(T, :curly) && return typebasename(T.args[1])
  Meta.isexpr(T, :.) && T.args[end] isa QuoteNode && return T.args[end].value
  T isa Symbol && return T
  return nothing
end

istypeannotation(T) = typebasename(T) === :Type

# Name and annotation of an argument `x`, `x::T`, `::T` or `x::T = default`; `rename!` names an unnamed argument
function argumentparts(arg)
  vararg = false
  if Meta.isexpr(arg, :kw)
    arg = arg.args[1]
  end
  if Meta.isexpr(arg, :...)
    vararg = true
    arg = arg.args[1]
  end
  arg isa Symbol && return arg, nothing, vararg
  if Meta.isexpr(arg, :(::))
    length(arg.args) == 2 && arg.args[1] isa Symbol && return arg.args[1], arg.args[2], vararg
    length(arg.args) == 1 && return nothing, arg.args[1], vararg
  end
  throw(ArgumentError("@cached does not support the argument `$arg`; use `x`, `x::T`, `::T`, defaults or `x...`"))
end

# Give an unnamed argument (`::T`, `::T...`, `::T = default`) a name
function nameargument(arg, name::Symbol)
  if Meta.isexpr(arg, :kw)
    return Expr(:kw, nameargument(arg.args[1], name), arg.args[2])
  elseif Meta.isexpr(arg, :...)
    return Expr(:..., nameargument(arg.args[1], name))
  elseif Meta.isexpr(arg, :(::)) && length(arg.args) == 1
    return Expr(:(::), name, arg.args[1])
  end
  return arg
end

function expandmethod(scope::Symbol, options, def)
  version = bytes2hex(sha256(string(Base.remove_linenums!(deepcopy(def)))))
  def = deepcopy(def)
  sig, body = def.args
  call = signaturecall(sig)
  isnothing(call) && throw(ArgumentError("@cached expects a method definition, got `$sig`"))

  callee = call.args[1]
  if !Meta.isexpr(callee, :(::))
    throw(ArgumentError("@cached method definitions must be of a callable parameter, " *
                        "`(params::MyParameters)(...)`, got `$callee`"))
  end
  if length(callee.args) == 1
    callee = Expr(:(::), gensym("params"), callee.args[1])
    call.args[1] = callee
  end
  paramsname, paramstype = callee.args
  name = something(options.name, typebasename(paramstype), Symbol(string(paramstype)))

  # Keyword arguments and positional arguments
  rest = call.args[2:end]
  kwargs = !isempty(rest) && Meta.isexpr(rest[1], :parameters) ? popfirst!(rest).args : Any[]
  if isempty(rest)
    throw(ArgumentError("@cached method of $paramstype must take the algorithm or its type as first argument"))
  end
  positional = Any[]
  for (i, arg) in enumerate(rest)
    argname, _, vararg = argumentparts(arg)
    if isnothing(argname)
      argname = gensym(i == 1 ? "algorithm" : "input")
      rest[i] = nameargument(arg, argname)
    end
    push!(positional, (argname, vararg))
  end
  call.args[2:end] = isempty(kwargs) ? rest : Any[Expr(:parameters, kwargs...), rest...]

  _, algoannotation, _ = argumentparts(rest[1])
  takestype = !isnothing(algoannotation) && istypeannotation(algoannotation)
  if scope === :shared && !takestype
    throw(ArgumentError("@cached :shared on a step of $paramstype whose method takes the algorithm instance; " *
                        "use :algorithm or take the type, `::Type{<:MyAlgorithm}`"))
  end

  if isnothing(options.key)
    algoname = positional[1][1]
    values = Any[paramsname, :($AbstractImageReconstruction.algorithmtype($algoname))]
    argnames = String[string(paramsname), "algorithm"]
    for (argname, vararg) in positional[2:end]
      push!(values, argname)
      push!(argnames, vararg ? "$argname..." : string(argname))
    end
    for kwarg in kwargs
      argname, _, vararg = argumentparts(kwarg)
      push!(values, vararg ? :($Base.values($argname)) : argname)
      push!(argnames, vararg ? "$argname..." : string(argname))
    end
    keyvalues = Expr(:tuple, values...)
  else
    keyvalues, argnames = keyoption(options.key)
  end
  inputs = Any[argname for (argname, _) in positional[2:end]]
  for kwarg in kwargs
    argname, _, vararg = argumentparts(kwarg)
    push!(inputs, vararg ? :($Base.values($argname)) : argname)
  end

  site = CacheSite(scope, name, options.maxsize, Tuple(argnames), version)
  newbody = Expr(:block, :(return $AbstractImageReconstruction.cached(() -> $body, $site, () -> $keyvalues,
                                                                      () -> $(Expr(:tuple, inputs...)))))
  return :($Base.@__doc__ $(Expr(def.head, sig, newbody)))
end

function keyoption(key)
  if Meta.isexpr(key, :tuple) && !any(arg -> Meta.isexpr(arg, :parameters) || Meta.isexpr(arg, :...), key.args)
    return key, String[string(arg) for arg in key.args]
  end
  return Expr(:tuple, key), String[string(key)]
end

function expandcall(scope::Symbol, options, call)
  callee = call.args[1]
  name = options.name
  if isnothing(name)
    name = typebasename(callee)
    if isnothing(name)
      throw(ArgumentError("@cached cannot name the cache of the call of `$callee`; pass `name=:name`"))
    end
  end

  bindings = Any[]
  f = gensym("f")
  push!(bindings, :($f = $callee))
  callargs = Any[]
  values = Any[f]
  argnames = String[string(callee)]
  kwitems = Any[]
  for arg in call.args[2:end]
    if Meta.isexpr(arg, :parameters)
      append!(kwitems, arg.args)
    elseif Meta.isexpr(arg, :kw)
      push!(kwitems, arg)
    elseif Meta.isexpr(arg, :...)
      var = gensym("args")
      push!(bindings, :($var = $(arg.args[1])))
      push!(callargs, Expr(:..., var))
      push!(values, var)
      push!(argnames, string(arg))
    else
      var = gensym("arg")
      push!(bindings, :($var = $arg))
      push!(callargs, :($AbstractImageReconstruction.unwrapkey($var)))
      push!(values, var)
      push!(argnames, string(arg))
    end
  end
  if !isempty(kwitems)
    kw = gensym("kwargs")
    push!(bindings, :($kw = $(Expr(:tuple, Expr(:parameters, kwitems...)))))
    callexpr = Expr(:call, f, Expr(:parameters, :(map($AbstractImageReconstruction.unwrapkey, $kw)...)),
                    callargs...)
    push!(values, kw)
    push!(argnames, "keyword arguments")
  else
    callexpr = Expr(:call, f, callargs...)
  end

  inputs = Expr(:tuple, values[2:end]...)
  if isnothing(options.key)
    keyvalues = Expr(:tuple, values...)
  else
    keyvalues, argnames = keyoption(options.key)
  end
  site = CacheSite(scope, name, options.maxsize, Tuple(argnames), nothing)
  return Expr(:let, Expr(:block, bindings...),
              :($AbstractImageReconstruction.cached(() -> $callexpr, $site, () -> $keyvalues, () -> $inputs)))
end
