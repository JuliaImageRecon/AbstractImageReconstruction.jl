# Plan files: types and functions by name, values, plans and links, the header and recovery of older plans

export savePlan, loadPlan
@compat public SavedPlan, SavedValue

# Version of the syntax of plan files of AbstractImageReconstruction
const SYNTAX = 1

const FILE_KEYS = ("modality", "version", "syntax", "caches", "plan", "form")

const TomlTable = Dict{String, Any}

# State of saving or loading: the style, its modality, the registered modules, the path of the property, the links
# found while loading, the modality version of the file and what the recovery hooks changed
struct PlanContext
  style::AbstractPlanStyle
  modality::AbstractModality
  modules::Vector{Module}
  path::String
  # Plan, property, link in the file, path, and whether the value was recovered
  links::Vector{Tuple{RecoPlan, Symbol, Any, String, Bool}}
  version::Union{Nothing, VersionNumber}
  recovered::Vector{String}
end
PlanContext(style::AbstractPlanStyle, version = nothing) =
  PlanContext(style, modality(style), registeredmodules(style), "", [], version, String[])
at(ctx::PlanContext, path::AbstractString) =
  PlanContext(ctx.style, ctx.modality, ctx.modules, String(path), ctx.links, ctx.version, ctx.recovered)

const PLANCONTEXT = ScopedValue{Union{Nothing, PlanContext}}(nothing)

# Context of a call of the default `lower` or `lift` of the modality `m`
function plancontext(m::AbstractModality)
  ctx = PLANCONTEXT[]
  !isnothing(ctx) && isequal(ctx.modality, m) && return ctx
  return PlanContext(m)
end

joinpathname(path::AbstractString, name) = isempty(path) ? string(name) : string(path, ".", name)
joinpathindex(path::AbstractString, i::Integer) = string(path, "[", i, "]")

cannotsave(path::AbstractString, message) =
  ArgumentError("cannot save " * (isempty(path) ? "the plan" : "property `$path`") * ": " * message)

########################################################################################################################
# Names of types and functions
########################################################################################################################

# Whether `mod` is Base, Core or one of their submodules
function isbasemodule(mod::Module)
  while true
    (mod === Base || mod === Core) && return true
    parentmodule(mod) === mod && return false
    mod = parentmodule(mod)
  end
end

identstring(s::Symbol) = Base.isidentifier(s) ? string(s) : string("var\"", s, "\"")

# Path of `mod` from a registered module, as names, or `nothing`
function registeredpath(ctx::PlanContext, mod::Module)
  steps = Symbol[]
  m = mod
  while true
    any(r -> r === m, ctx.modules) && return pushfirst!(reverse!(steps), nameof(m))
    parentmodule(m) === m && return nothing
    push!(steps, nameof(m))
    m = parentmodule(m)
  end
end

# Name of the binding `name` of `mod` holding the type `obj`: plain for names of Base, else with the module path from a
# registered module (or from Base or Core). `nothing` if the module is not registered.
function bindingname(ctx::PlanContext, mod::Module, name::Symbol, obj)
  if isbasemodule(mod)
    isdefined(Base, name) && getfield(Base, name) === obj && return identstring(name)
    return join(map(identstring, fullname(mod)), ".") * "." * identstring(name)
  end
  steps = registeredpath(ctx, mod)
  isnothing(steps) && return nothing
  return join(map(identstring, steps), ".") * "." * identstring(name)
end

function notregistered(ctx::PlanContext, what, mod::Module)
  return "$what is defined in module `$mod`, which is not registered for $(modalityname(ctx.modality)); " *
         "add it with `addmodule!`"
end

# Name of a type as written to files, with its parameters
function typestring(ctx::PlanContext, T, path::AbstractString)
  if T isa UnionAll
    wrapper = Base.unwrap_unionall(T).name.wrapper
    wrapper === T || throw(cannotsave(path, "the type `$T` has free type parameters"))
    return wrappername(ctx, T, path)
  elseif T isa DataType
    name = wrappername(ctx, T.name.wrapper, path)
    isempty(T.parameters) && return T === T.name.wrapper ? name : name * "{}"
    return name * "{" * join(map(p -> paramstring(ctx, p, path), T.parameters), ", ") * "}"
  elseif T isa Union
    return "Union{" * join(map(t -> typestring(ctx, t, path), Base.uniontypes(T)), ", ") * "}"
  end
  throw(cannotsave(path, "`$T` is not a type that can be named in a plan file"))
end

function wrappername(ctx::PlanContext, T, path::AbstractString)
  name = nameof(T)
  startswith(string(name), "#") && throw(cannotsave(path, "the type `$T` has no name"))
  mod = parentmodule(T)
  s = bindingname(ctx, mod, name, T)
  isnothing(s) && throw(cannotsave(path, notregistered(ctx, "the type `$T`", mod)))
  return s
end

function paramstring(ctx::PlanContext, p, path::AbstractString)
  p isa Type && return typestring(ctx, p, path)
  p isa Union{Bool, Int, Symbol} && return repr(p)
  if p isa Tuple
    # Such as the names of a `NamedTuple`
    items = map(q -> paramstring(ctx, q, path), p)
    return "(" * join(items, ", ") * (length(items) == 1 ? ",)" : ")")
  end
  throw(cannotsave(path, "the type parameter `$(repr(p))` of type $(typeof(p)) cannot be written to a plan file"))
end

# Name of a named function
function functionstring(ctx::PlanContext, f, path::AbstractString)
  f isa Function || throw(cannotsave(path, "a value of type $(typeof(f)) is not a function with a name"))
  name = nameof(f)
  if startswith(string(name), "#") || !isdefined(typeof(f), :instance)
    throw(cannotsave(path, "anonymous functions and closures cannot be saved; use a function with a name"))
  end
  mod = parentmodule(f)
  if !(isdefined(mod, name) && getfield(mod, name) === f)
    throw(cannotsave(path, "the function `$f` is not bound to its name in module `$mod`"))
  end
  # Functions come from registered modules only, also those of Base, so that a file cannot call other functions
  steps = registeredpath(ctx, mod)
  if isnothing(steps) && isbasemodule(mod)
    throw(cannotsave(path, "the function `$f` is a function of Julia's module `$mod`; plan files name " *
                           "functions of the registered modules only, so that loading calls no other function"))
  end
  isnothing(steps) && throw(cannotsave(path, notregistered(ctx, "the function `$f`", mod)))
  return join(map(identstring, [steps; name]), ".")
end

function parsename(s::AbstractString, path::AbstractString)
  try
    return Meta.parse(s; raise = true)
  catch
    throw(PlanError(path, "`$s` is not a valid type or function name"))
  end
end

# Type of the name `s` of a file
function parsetype(ctx::PlanContext, s::AbstractString, path::AbstractString)
  T = evaltype(ctx, parsename(s, path), s, path)
  (T isa Type || T isa Core.TypeofVararg) || throw(PlanError(path, "`$s` is not a type"))
  return T
end

# Function of the name `s` of a file
function parsefunction(ctx::PlanContext, s::AbstractString, path::AbstractString)
  ex = parsename(s, path)
  parts = dottedparts(ex)
  isnothing(parts) && throw(PlanError(path, "`$s` is not a function name"))
  f = evalname(ctx, parts, s, path, "function")
  (f isa Function && !(f isa Type)) || throw(PlanError(path, "`$s` is not a function"))
  return f
end

function dottedparts(ex)
  ex isa Symbol && return Symbol[ex]
  if ex isa Expr && ex.head === :. && length(ex.args) == 2 && ex.args[2] isa QuoteNode && ex.args[2].value isa Symbol
    parts = dottedparts(ex.args[1])
    return isnothing(parts) ? nothing : push!(parts, ex.args[2].value)
  end
  return nothing
end

function registerednames(ctx::PlanContext)
  return join(map(m -> "`$(nameof(m))`", ctx.modules), ", ")
end

# Object named by `parts`: a path from a registered module. Types may also be names of Base or paths from Base or
# Core; functions come from registered modules only.
function evalname(ctx::PlanContext, parts::Vector{Symbol}, s, path, what)
  istype = what == "type"
  unknown() = PlanError(path, "unknown $what `$s`")
  fits(obj) = istype ? (obj isa Type || obj isa Core.TypeofVararg) : (obj isa Function && !(obj isa Type))
  if length(parts) == 1
    name = parts[1]
    if istype && isdefined(Base, name) && fits(getfield(Base, name))
      return getfield(Base, name)
    end
    throw(istype ? unknown() : PlanError(path, "the function `$s` is not in the registered modules of " *
                                               "$(modalityname(ctx.modality)) ($(registerednames(ctx)))"))
  end
  first = parts[1]
  roots = Module[m for m in ctx.modules if nameof(m) === first]
  if istype && isempty(roots)
    first === :Base && push!(roots, Base)
    first === :Core && push!(roots, Core)
  end
  if isempty(roots)
    throw(PlanError(path, "the $what `$s` is not in the registered modules of $(modalityname(ctx.modality)) " *
                          "($(registerednames(ctx)))"))
  end
  for root in roots
    m = root
    found = true
    for step in parts[2:end-1]
      next = isdefined(m, step) ? getfield(m, step) : nothing
      if !(next isa Module) || next === m || parentmodule(next) !== m
        found = false
        break
      end
      m = next
    end
    found || continue
    name = parts[end]
    isdefined(m, name) || continue
    obj = getfield(m, name)
    fits(obj) && (obj isa Core.TypeofVararg || parentmodule(obj) === m) && return obj
  end
  throw(unknown())
end

function evaltype(ctx::PlanContext, ex, s, path)
  invalid() = PlanError(path, "`$s` is not a valid type name")
  parts = dottedparts(ex)
  !isnothing(parts) && return evalname(ctx, parts, s, path, "type")
  if ex isa Expr && ex.head === :curly
    f = evaltype(ctx, ex.args[1], s, path)
    params = map(p -> evalparam(ctx, p, s, path), ex.args[2:end])
    return try
      Core.apply_type(f, params...)
    catch
      throw(invalid())
    end
  end
  throw(invalid())
end

function evalparam(ctx::PlanContext, ex, s, path)
  (ex isa Int || ex isa Bool) && return ex
  ex isa QuoteNode && ex.value isa Symbol && return ex.value
  ex isa Expr && ex.head === :quote && length(ex.args) == 1 && ex.args[1] isa Symbol && return ex.args[1]
  if ex isa Expr && ex.head === :call && length(ex.args) == 2 && ex.args[1] === :Symbol && ex.args[2] isa String
    return Symbol(ex.args[2])
  end
  ex isa Expr && ex.head === :tuple && return Tuple(map(p -> evalparam(ctx, p, s, path), ex.args))
  return evaltype(ctx, ex, s, path)
end

########################################################################################################################
# Values
########################################################################################################################

"""
    StructUtils.lower(style::AbstractPlanStyle, x)

Lower the value `x` of a property for a plan file with `style` to plain data: a `Dict{String, Any}`, a vector, a
string, a boolean, an integer or a float, whose entries are plain data or values that are lowered again. A package
defines methods for the value types of its modality, `StructUtils.lower(::MyModality, x::MyType)`, together with
[`StructUtils.lift`](@ref StructUtils.lift(::AbstractPlanStyle, ::Type{T}, ::Any) where {T}). Keys that start with
`_` belong to AbstractImageReconstruction; `lower` does not return them. Methods that a caller's style does not define
fall back to its modality, and those of a modality to the defaults of AbstractImageReconstruction:

- booleans, integers, floats and strings as they are (integers as `Int64`, floats as `Float64`);
- symbols and enums by their name, `nothing` as an empty dictionary;
- `Vector`s and `Tuple`s element by element, `NamedTuple`s as a dictionary of their entries and `UnitRange`s as a
  dictionary with `start` and `stop`;
- types and named functions by their name in the registered modules of the modality, see [`PlanRegistry`](@ref).

If the declared type of the property does not determine the concrete type of the value (a `Union`, an abstract type,
`Any` or a free type parameter), [`savePlan`](@ref) writes the type with the value, as
`{ _type = "<name>", _value = <lowered value> }`; the elements of vectors and tuples likewise with the declared element
type. Values that are read as their type from their plain data alone are written without a type: types and functions
by their name, and `Int64`, `Float64`, `Bool` and `String` values, except a string that names a type or function of
the declared type. In a property declared as a `Vector` or `Tuple` type, vectors and tuples
are written by their elements without a type of their own; in a property of another type, such as `AbstractVector` or
`Any`, they are written with their type.

Every value that these defaults write, the defaults of
[`StructUtils.lift`](@ref StructUtils.lift(::AbstractPlanStyle, ::Type{T}, ::Any) where {T}) read back, as a property
and as a field of a struct saved by its fields with `StructUtils.make(Dict{String, Any}, x)` and
`StructUtils.make(style, T, source)`. Methods of a modality keep the same rule: `lift` reads what `lower` writes.
Fields of such a struct are written without types; a field of an abstract type whose value is of another kind, such as
an `Int32` or a struct, needs a `lift` method of the modality for the type of that field. A struct whose
constructors do not fit `StructUtils.make`, which calls `T` with the values of the fields, gets its own `lift` method
of the modality that builds it.

[`savePlan`](@ref) throws an `ArgumentError` that names the property for a value without a method.
"""
StructUtils.lower(style::AbstractPlanStyle, x) = StructUtils.lower(modality(style), x)
StructUtils.lower(::AbstractModality, x) = x
StructUtils.lower(::AbstractModality, x::Bool) = x
StructUtils.lower(::AbstractModality, x::Integer) = Int64(x)
StructUtils.lower(::AbstractModality, x::AbstractFloat) = Float64(x)
StructUtils.lower(::AbstractModality, x::AbstractString) = String(x)
StructUtils.lower(::AbstractModality, x::Union{Symbol, Enum}) = string(Symbol(x))
StructUtils.lower(::AbstractModality, ::Nothing) = TomlTable()
StructUtils.lower(::AbstractModality, x::Union{Vector, Tuple}) = Any[x...]
StructUtils.lower(::AbstractModality, x::NamedTuple) = Dict{String, Any}(string(k) => v for (k, v) in pairs(x))
StructUtils.lower(::AbstractModality, x::UnitRange) = Dict{String, Any}("start" => first(x), "stop" => last(x))
StructUtils.lower(m::AbstractModality, x::Type) = (ctx = plancontext(m); typestring(ctx, x, ctx.path))
StructUtils.lower(m::AbstractModality, f::Function) = (ctx = plancontext(m); functionstring(ctx, f, ctx.path))

"""
    StructUtils.lift(style::AbstractPlanStyle, ::Type{T}, source)

Lift a value of type `T` from the plain data `source` that
[`StructUtils.lower`](@ref StructUtils.lower(::AbstractPlanStyle, ::Any)) returned, with `style`, and return the value
and a state, as `StructUtils.lift` does: `(value, source)`. `T` is the declared type of the property, or the type saved
with the value if the declared type does not determine it, so `T` is concrete, except for vectors, tuples, types and
functions; in a field of a struct read with `StructUtils.make`, `T` is the declared type of the field. The value must
be of type `T`. Methods that a caller's style does not define fall back to its modality, and those of a modality to the
defaults of AbstractImageReconstruction, the counterparts of those of `lower`: an empty dictionary is `nothing` for
every `T` that admits `nothing`, vectors, tuples and named tuples are lifted entry by entry with the entry types of
`T`, unit ranges from their `start` and `stop`, and
strings are types or functions of the registered modules for a `T` that admits them (for a `T` that also admits
strings, a string that names no type or function of type `T` stays a string). Fields of structs saved with
`StructUtils.make` have no types saved with them, so a string in a field of type `Any` whose text names a type or
function of the registered modules loads as that type or function. Other values are converted with
`StructUtils.lift(T, source)`, which covers numbers, strings, symbols and enums.
"""
StructUtils.lift(style::AbstractPlanStyle, ::Type{T}, source) where {T} = StructUtils.lift(modality(style), T, source)
function StructUtils.lift(m::AbstractModality, ::Type{T}, source) where {T}
  source isa AbstractDict && isempty(source) && Nothing <: T && return nothing, source
  if source isa AbstractString && admitsnames(T)
    obj = resolvename(plancontext(m), T, source)
    isnothing(obj) || return obj, source
  end
  return StructUtils.lift(T, source), source
end
# `StructUtils.make` reads a field whose type admits `nothing` as `nothing` for a null-like source
StructUtils.nulllike(::AbstractPlanStyle, source::AbstractDict) = isempty(source)
# Resolve the ambiguities with the method of StructUtils for 0-dimensional arrays
StructUtils.lift(style::AbstractPlanStyle, ::Type{A}, source) where {T, A <: AbstractArray{T, 0}} =
  StructUtils.lift(modality(style), A, source)
StructUtils.lift(::AbstractModality, ::Type{A}, source) where {T, A <: AbstractArray{T, 0}} =
  (StructUtils.lift(A, source), source)

function StructUtils.lift(m::AbstractModality, ::Type{T}, source::AbstractVector) where {T <: AbstractVector}
  ctx = plancontext(m)
  E = something(elementbound(T), Any)
  return E[liftvalue(at(ctx, joinpathindex(ctx.path, i)), E, r) for (i, r) in enumerate(source)], source
end
function StructUtils.lift(m::AbstractModality, ::Type{T}, source::AbstractVector) where {T <: Tuple}
  ctx = plancontext(m)
  return Tuple(liftvalue(at(ctx, joinpathindex(ctx.path, i)), tupleelementbound(T, i), r)
               for (i, r) in enumerate(source)), source
end
function StructUtils.lift(m::AbstractModality, ::Type{T}, source::AbstractDict) where {T <: NamedTuple}
  ctx = plancontext(m)
  values = (liftvalue(at(ctx, joinpathname(ctx.path, k)), fieldtype(T, k), source[string(k)]) for k in fieldnames(T))
  return T(Tuple(values)), source
end
StructUtils.lift(::AbstractModality, ::Type{T}, source::AbstractDict) where {T <: UnitRange} =
  T(source["start"], source["stop"]), source
StructUtils.lift(m::AbstractModality, ::Type{T}, source::AbstractString) where {T <: Type} =
  (ctx = plancontext(m); (parsetype(ctx, source, ctx.path), source))
StructUtils.lift(m::AbstractModality, ::Type{T}, source::AbstractString) where {T <: Function} =
  (ctx = plancontext(m); (parsefunction(ctx, source, ctx.path), source))

# Declared type of entry `i` of the tuple type `D`
function tupleelementbound(D, i::Int)
  u = Base.unwrap_unionall(D)
  (u isa DataType && u.name === Tuple.name) || return Any
  params = u.parameters
  isempty(params) && return Any
  if i <= length(params) && !(params[i] isa Core.TypeofVararg)
    p = params[i]
  else
    last(params) isa Core.TypeofVararg || return Any
    p = last(params).T
  end
  return p isa TypeVar ? p.ub : p
end

# Whether a value of the declared type `D` is saved with its type. Types and functions are saved by name, vectors and
# tuples by their elements.
savedwithtype(D) = !(isconcretetype(D) || D <: Type || D <: Function || D <: Vector || D <: Tuple)

const PLAIN_TYPES = Union{Bool, Int64, Float64, String}

# Whether values of the declared type `D` may be types or functions, which are saved by their name
admitsnames(D) = typeintersect(D, Union{Type, Function}) !== Union{}

# Whether `x` is saved without its type in a property of declared type `D`: its plain data is read as its type anyway.
# A string that names a type or function of type `D` would be read as that and keeps its type.
untagged(ctx::PlanContext, D, x) = x isa Union{Type, Function} ||
  (x isa PLAIN_TYPES && x isa D && !(x isa String && admitsnames(D) && !isnothing(resolvename(ctx, D, x))))

# Type or function of type `D` named by the string `s`, or `nothing`
function resolvename(ctx::PlanContext, D, s::AbstractString)
  for parse in (parsetype, parsefunction)
    obj = try
      parse(ctx, s, ctx.path)
    catch err
      err isa PlanError || rethrow()
      continue
    end
    obj isa D && return obj
  end
  return nothing
end

# Plain data of `x`, of declared type `D`, for the property at `ctx.path`
function lowervalue(ctx::PlanContext, D, x)
  ismissing(x) && throw(cannotsave(ctx.path, "`missing` cannot be saved as part of a value"))
  if savedwithtype(D) && !untagged(ctx, D, x)
    T = typeof(x)
    return TomlTable("_type" => typestring(ctx, T, ctx.path), "_value" => lowervalue(ctx, T, x))
  end
  raw = try
    with(() -> StructUtils.lower(ctx.style, x), PLANCONTEXT => ctx)
  catch err
    err isa ArgumentError && rethrow()
    throw(cannotsave(ctx.path, sprint(showerror, err)))
  end
  if raw === x && !(x isa PLAIN_TYPES)
    T = nameof(typeof(x))
    throw(cannotsave(ctx.path, "a value of type $(typeof(x)) cannot be saved; define " *
                               "`StructUtils.lower(::$(typeof(ctx.modality)), x::$T)` and " *
                               "`StructUtils.lift(::$(typeof(ctx.modality)), ::Type{<:$T}, source)`"))
  end
  if raw isa AbstractDict && any(k -> startswith(string(k), "_"), keys(raw))
    throw(cannotsave(ctx.path, "`StructUtils.lower` returned keys that start with `_`; these belong to " *
                               "AbstractImageReconstruction, which saves the types of values itself"))
  end
  # The elements of a vector or tuple that `lower` returned as they are, with their declared types
  if x isa Union{Vector, Tuple} && raw isa Vector && length(raw) == length(x) && all(splat(===), zip(raw, x))
    E(i) = x isa Tuple ? tupleelementbound(D, i) : something(elementbound(D), Any)
    return Any[lowervalue(at(ctx, joinpathindex(ctx.path, i)), E(i), v) for (i, v) in enumerate(raw)]
  end
  return plainvalue(ctx, raw)
end

# Plain data of a lowered value: entries of dictionaries and vectors that are no plain data are lowered again
plainvalue(ctx::PlanContext, raw::PLAIN_TYPES) = raw
plainvalue(ctx::PlanContext, raw::AbstractDict) = TomlTable(string(k) => plainvalue(ctx, v) for (k, v) in raw)
plainvalue(ctx::PlanContext, raw::Vector) = Any[plainvalue(ctx, v) for v in raw]
plainvalue(ctx::PlanContext, raw) = lowervalue(ctx, typeof(raw), raw)

# Value of declared type `D` read from `raw` for the property at `ctx.path`
function liftvalue(ctx::PlanContext, D, raw)
  if raw isa AbstractDict && haskey(raw, "_type")
    istagged(raw) ||
      throw(PlanError(ctx.path, "a value with its type is a table of `_type`, a type name, and `_value`"))
    name = raw["_type"]
    T = try
      parsetype(ctx, name, ctx.path)
    catch err
      err isa PlanError || rethrow()
      recovered = recoveredtype(ctx, name, plaindata(raw["_value"]), err)
      recovered isa Pair || return checkedvalue(ctx, D, recovered, "`recovertype` returned a value")
      recovered.first <: D || throw(PlanError(ctx.path, "`recovertype` returned type $(recovered.first) for " *
                                                        "`$name`, which is not a subtype of $D"))
      return liftvalue(ctx, recovered.first, recovered.second)
    end
    (T isa Type && T <: D) || throw(PlanError(ctx.path, "the type `$name` is not a subtype of $D"))
    return liftvalue(ctx, T, raw["_value"])
  end
  if savedwithtype(D)
    obj = raw isa AbstractString && admitsnames(D) ? resolvename(ctx, D, raw) : nothing
    isnothing(obj) || return obj
    raw isa PLAIN_TYPES && raw isa D && return liftvalue(ctx, typeof(raw), raw)
    throw(PlanError(ctx.path, "the value has no type, and its declared type $D does not determine it; write " *
                              "`{ _type = \"<type>\", _value = <value> }`"))
  end
  result = try
    with(() -> StructUtils.lift(ctx.style, D, raw), PLANCONTEXT => ctx)
  catch err
    err isa PlanError && rethrow()
    throw(PlanError(ctx.path, err))
  end
  if !(result isa Tuple && length(result) == 2)
    throw(PlanError(ctx.path, "`StructUtils.lift(::$(typeof(ctx.style)), ::Type{$D}, source)` returned no tuple " *
                              "of the value and a state"))
  end
  return checkedvalue(ctx, D, first(result), "the value read for type $D is")
end

checkedvalue(ctx::PlanContext, D, value, what) =
  value isa D ? value : throw(PlanError(ctx.path, "$what of type $(typeof(value)), not of type $D"))

# Whether `raw` is a value with its type, a table of `_type` and `_value`
istagged(raw) =
  raw isa AbstractDict && length(raw) == 2 && get(raw, "_type", nothing) isa String && haskey(raw, "_value")

# Table of a plan: its type, its set values and its links
function lowerplan(ctx::PlanContext, plan::RecoPlan{T}) where {T}
  table = TomlTable("_type" => typestring(ctx, T, ctx.path))
  links = TomlTable()
  for name in propertynames(plan)
    prop = properties(plan)[name]
    path = joinpathname(ctx.path, name)
    set = prop.set
    D = type(plan, name)
    if set isa RecoPlan
      table[string(name)] = lowerplan(at(ctx, path), set)
    elseif containsplans(set)
      E = something(elementbound(D), Any)
      table[string(name)] = Any[v isa RecoPlan ? lowerplan(at(ctx, joinpathindex(path, i)), v) :
                                lowervalue(at(ctx, joinpathindex(path, i)), E, v) for (i, v) in enumerate(set)]
    elseif !ismissing(set)
      table[string(name)] = lowervalue(at(ctx, path), D, set)
    end
    if !isnothing(prop.link)
      links[string(name)] = TomlTable("fn" => functionstring(ctx, prop.link.fn, path),
                                      "sources" => Any[sourcestring(s) for s in prop.link.sources])
    end
  end
  isempty(links) || (table["_links"] = links)
  return table
end

sourcestring(s::SourcePath) = join([fill("^", s.up); pathstring(s.down)], ".")

function parsesource(s::AbstractString, path::AbstractString)
  up = 0
  rest = s
  while startswith(rest, "^")
    up += 1
    rest = rest == "^" ? "" : (startswith(rest, "^.") ? rest[3:end] : throw(PlanError(path, "invalid source `$s`")))
  end
  isempty(rest) && throw(PlanError(path, "invalid source `$s`: it names no property"))
  down = try
    parsepath(rest)
  catch
    throw(PlanError(path, "invalid source `$s`"))
  end
  (isempty(down) || !(first(down) isa Symbol) || !(last(down) isa Symbol)) &&
    throw(PlanError(path, "invalid source `$s`: a source starts and ends with a property name"))
  return SourcePath(up, down)
end


########################################################################################################################
# Plans
########################################################################################################################

# Plan of a table of a file; links are collected and set once the tree is complete
function makeplan(ctx::PlanContext, dict)
  path = ctx.path
  dict isa AbstractDict || throw(PlanError(path, "expected a table for a plan"))
  haskey(dict, "_type") || throw(PlanError(path, "the plan has no `_type`"))
  name = dict["_type"]
  name isa String || throw(PlanError(path, "`_type` is not a string"))
  links = get(dict, "_links", TomlTable())
  links isa AbstractDict || throw(PlanError(joinpathname(path, "_links"), "`_links` is not a table"))
  # Whether a recovery hook changed the plan; its links are then set only if they still resolve
  recovered = false
  T = try
    parsetype(ctx, name, path)
  catch err
    err isa PlanError || rethrow()
    result = recoveredtype(ctx, name, savedproperties(dict), err)
    (result isa Pair && result.second isa AbstractDict) ||
      throw(PlanError(path, "`recovertype` returned no pair of a type and the properties of the plan `$name`"))
    recovered = true
    dict = result.second
    result.first
  end
  (T isa Type && T <: PlanTarget) ||
    throw(PlanError(path, "`$name` is not a type of parameters or of an algorithm"))
  plan = emptyplan(T)
  available = propertynames(plan)
  raws = Dict{Symbol, Any}(Symbol(k) => v for (k, v) in dict if Symbol(k) in available)
  links = TomlTable(links)
  for (k, v) in dict
    (k in ("_type", "_links") || Symbol(k) in available) && continue
    result = recoveredproperty(at(ctx, joinpathname(path, k)), T, k, v, available)
    recovered = true
    link = pop!(links, k, nothing)
    isnothing(result) && continue
    haskey(raws, result.first) &&
      throw(PlanError(joinpathname(path, result.first), "`recoverproperty` gave property `$(result.first)` for " *
                                                        "`$k`, which the plan has already"))
    raws[result.first] = result.second
    isnothing(link) || (links[string(result.first)] = link)
  end
  for name in available
    haskey(raws, name) || continue
    ppath = joinpathname(path, name)
    value = readproperty(at(ctx, ppath), plan, name, raws[name])
    try
      setproperty!(plan, name, value)
    catch err
      err isa PlanError || rethrow()
      throw(PlanError(ppath, err.cause, err.names))
    end
  end
  for (k, link) in links
    if !(Symbol(k) in available)
      if recovered
        push!(ctx.recovered, "$(reportpath(joinpathname(path, k))): link dropped, the property does not exist")
        continue
      end
      names = rankednames(Symbol(k), collect(available))
      throw(PlanError(joinpathname(path, k), "the link names property `$k`, which does not exist in " *
                                             "RecoPlan{$(nameof(T))}" * availabletext(names), String.(names)))
    end
    push!(ctx.links, (plan, Symbol(k), link, joinpathname(path, k), recovered))
  end
  return plan
end

# Value of a property: a plan, a vector with plans, or a value
function readproperty(ctx::PlanContext, plan::RecoPlan, name::Symbol, raw)
  D = type(plan, name)
  isplantable(ctx, D, raw) && return makeplan(ctx, raw)
  E = something(elementbound(D), Any)
  if raw isa AbstractVector && any(r -> isplantable(ctx, E, r), raw)
    return map(enumerate(raw)) do (i, r)
      element = at(ctx, joinpathindex(ctx.path, i))
      isplantable(element, E, r) ? makeplan(element, r) : liftvalue(element, E, r)
    end
  end
  return liftvalue(ctx, D, raw)
end

# Whether `raw` is the table of a plan for a property of declared type `D`
function isplantable(ctx::PlanContext, D, raw)
  (raw isa AbstractDict && haskey(raw, "_type") && typeintersect(D, PlanTarget) !== Union{}) || return false
  # A plan is expected: `makeplan` reports an invalid type
  D <: PlanTarget && return true
  T = try
    parsetype(ctx, raw["_type"], ctx.path)
  catch
    # A plan of a type that does not resolve is recovered by `makeplan`, a value with its type by `liftvalue`
    return !istagged(raw)
  end
  return T isa Type && T <: PlanTarget
end

function setlinks!(ctx::PlanContext, plan::RecoPlan)
  for (target, name, link, path, recovered) in ctx.links
    try
      setlink!(ctx, target, name, link, path, recovered)
    catch err
      (recovered && err isa PlanError) || rethrow()
      push!(ctx.recovered, "$(reportpath(path)): link dropped, $(sprint(showerror, err))")
    end
  end
  update!(plan) do changes
    append!(changes.recompute, linkedproperties(plan))
  end
  return plan
end

# Set the link of property `name` of `target` from its table `link`; of a recovered plan only if its sources exist
function setlink!(ctx::PlanContext, target::RecoPlan, name::Symbol, link, path::AbstractString, recovered::Bool)
  (link isa AbstractDict && haskey(link, "fn") && haskey(link, "sources")) ||
    throw(PlanError(path, "a link is a table with `fn` and `sources`"))
  (link["fn"] isa String && link["sources"] isa AbstractVector && all(s -> s isa String, link["sources"])) ||
    throw(PlanError(path, "`fn` of a link is a function name and `sources` a list of paths"))
  isempty(link["sources"]) && throw(PlanError(path, "the link has no sources"))
  fn = parsefunction(ctx, link["fn"], path)
  sources = SourcePath[parsesource(s, path) for s in link["sources"]]
  for s in sources
    recovered && isnothing(resolvesource(target, s)) &&
      throw(PlanError(path, "the source `$(sourcestring(s))` does not exist"))
  end
  properties(target)[name].link = PlanLink(fn, sources)
  return nothing
end

########################################################################################################################
# Recovery of plans of older versions of the modality
########################################################################################################################

reportpath(path::AbstractString) = isempty(path) ? "the plan" : "`$path`"

"""
    SavedPlan(type::String, properties::Dict{String, Any}, links::Dict{String, Any} = Dict{String, Any}())

A plan as the recovery hooks [`recovertype`](@ref AbstractImageReconstruction.recovertype) and
[`recoverproperty`](@ref AbstractImageReconstruction.recoverproperty) get it within their data: `type` is the name of
its type as written in the file, with its module path, `properties` its properties as plain data, and `links` its
links as written in the file. A hook may move, copy or build a `SavedPlan`; wherever it puts one in the data it
returns, the plan is loaded, and recovered again if its type does not resolve.
"""
struct SavedPlan
  type::String
  properties::Dict{String, Any}
  links::Dict{String, Any}
end
SavedPlan(type::AbstractString, properties::AbstractDict) = SavedPlan(type, properties, Dict{String, Any}())

"""
    SavedValue(type::String, data)

A value saved with its type, as the recovery hooks [`recovertype`](@ref AbstractImageReconstruction.recovertype) and
[`recoverproperty`](@ref AbstractImageReconstruction.recoverproperty) get it within their data: `type` is the name of
its type as written in the file, with its module path, and `data` the plain data of the value. A hook may move, copy
or build a `SavedValue`; wherever it puts one in the data it returns, the value is loaded as `type`, and recovered
again if `type` does not resolve.
"""
struct SavedValue
  type::String
  data::Any
end

# Data of the data `raw` of a file for the recovery hooks: plans as `SavedPlan`s, values with their type as
# `SavedValue`s, without keys of AbstractImageReconstruction
function plaindata(raw)
  istagged(raw) && return SavedValue(raw["_type"], plaindata(raw["_value"]))
  if raw isa AbstractDict && haskey(raw, "_type") && raw["_type"] isa String
    links = get(raw, "_links", TomlTable())
    return SavedPlan(raw["_type"], savedproperties(raw), links isa AbstractDict ? TomlTable(links) : TomlTable())
  end
  raw isa AbstractDict && return savedproperties(raw)
  raw isa AbstractVector && return Any[plaindata(v) for v in raw]
  return raw
end
savedproperties(raw::AbstractDict) =
  TomlTable(string(k) => plaindata(v) for (k, v) in raw if !startswith(string(k), "_"))

# Data of a file of the data `x` that a hook returned
function rawdata(x)
  x isa SavedValue && return TomlTable("_type" => x.type, "_value" => rawdata(x.data))
  if x isa SavedPlan
    table = rawdata(x.properties)
    table["_type"] = x.type
    isempty(x.links) || (table["_links"] = x.links)
    return table
  end
  x isa AbstractDict && return TomlTable(string(k) => rawdata(v) for (k, v) in x)
  x isa AbstractVector && return Any[rawdata(v) for v in x]
  return x
end

# Type and data of a file, or a value, that `recovertype` gives for the type `name` that does not resolve; `plain` are
# the properties of the plan or the value saved with the type. Throw `err` if it gives `nothing`.
function recoveredtype(ctx::PlanContext, name::AbstractString, plain, err)
  result = recovertype(ctx.modality, String(name), plain, ctx.version)
  isnothing(result) && throw(err)
  if result isa Pair && result.first isa Type
    push!(ctx.recovered, "$(reportpath(ctx.path)): type `$name` recovered as $(result.first)")
    return result.first => rawdata(result.second)
  end
  push!(ctx.recovered, "$(reportpath(ctx.path)): value of type `$name` recovered")
  return result
end

# Name and raw data that `recoverproperty` gives for the property `k`, which type `T` does not have, or `nothing` to
# leave it out
function recoveredproperty(ctx::PlanContext, T, k::AbstractString, raw, available)
  result = recoverproperty(ctx.modality, T, String(k), plaindata(raw), ctx.version)
  if isnothing(result)
    names = rankednames(Symbol(k), collect(available))
    throw(PlanError(ctx.path, "property `$k` does not exist in RecoPlan{$(nameof(T))}" * availabletext(names),
                    String.(names)))
  end
  if ismissing(result)
    push!(ctx.recovered, "$(reportpath(ctx.path)): left out")
    return nothing
  end
  (result isa Pair && result.first isa Union{AbstractString, Symbol} && Symbol(result.first) in available) ||
    throw(PlanError(ctx.path, "`recoverproperty` returned neither `nothing`, `missing` nor a pair of a property " *
                              "name of RecoPlan{$(nameof(T))} and its data"))
  push!(ctx.recovered, "$(reportpath(ctx.path)): renamed to `$(result.first)`")
  return Symbol(result.first) => rawdata(result.second)
end

########################################################################################################################
# Files
########################################################################################################################

# Modality of a plan: of the first algorithm from the plan up to its root
function planmodality(plan::RecoPlan)
  p = plan
  while !isnothing(p)
    T = typeof(p).parameters[1]
    if T <: AbstractImageReconstructionAlgorithm
      m = modality(T)
      isnothing(m) || return m
    end
    p = parent(p)
  end
  throw(ArgumentError("the plan of $(typeof(plan).parameters[1]) has no modality; give the modality, as in " *
                      "`savePlan(file, plan, modality)`"))
end

function plantable(plan::RecoPlan, style::AbstractPlanStyle)
  ctx = PlanContext(style)
  m = ctx.modality
  table = TomlTable("modality" => modalityname(m), "syntax" => SYNTAX)
  version = planversion(m)
  isnothing(version) || (table["version"] = string(version))
  store = cachestore(plan)
  sizes = lock(() -> copy(store.sizes), store.lock)
  isempty(sizes) || (table["caches"] = TomlTable(string(k) => v for (k, v) in sizes))
  table["plan"] = with(() -> lowerplan(ctx, plan), PLANCONTEXT => ctx)
  return table
end

"""
    savePlan(file::Union{AbstractString, IO}, plan::RecoPlan, style::AbstractPlanStyle = modality of the plan)

Save `plan` as a TOML file for the modality of `style`. Without a style, the modality is that of the first algorithm
from `plan` up to its root, see [`modality`](@ref AbstractImageReconstruction.modality).

```toml
modality = "Radon"
syntax = 1          # of AbstractImageReconstruction
version = "1.2.0"   # of the modality

[plan]
_type = "OurRadonReco.DirectRadonAlgorithm"

    [plan.pre]
    _type = "OurRadonReco.RadonPreprocessingParameters"
    frames = [1, 2, 3]

        [plan.pre._links.numAverages]
        fn = "OurRadonReco.framecount"
        sources = ["frames"]
```

- The header names the modality, the syntax of the file and the version of the modality, if it has one; see
  [`planversion`](@ref AbstractImageReconstruction.planversion).
- Plans are tables with their type under `_type`: the module path from a registered module and the name, see
  [`PlanRegistry`](@ref). Missing properties are not written.
- A derived property is saved as its link, a set property with a link as its value and its link. A link has the name
  of its function, which must be a named function of a registered module (functions of `Base` only if `Base` is
  registered), and the paths of its sources relative to the plan (`^` for the parent: `"^.sf"`).
- The sizes set with [`cachesize!`](@ref) on the plan store are saved in the table `caches`.
- Values are saved with [`StructUtils.lower`](@ref StructUtils.lower(::AbstractPlanStyle, ::Any)) and the style.

A value without a `lower` method, such as an operator, a closure or an array of a device type, is an `ArgumentError`
that names the property. Nothing is written to a file then. Return `nothing`.
"""
function savePlan(file::AbstractString, plan::RecoPlan, style::AbstractPlanStyle = planmodality(plan))
  text = sprint(io -> savePlan(io, plan, style))
  write(file, text)
  return nothing
end
function savePlan(io::IO, plan::RecoPlan, style::AbstractPlanStyle = planmodality(plan))
  printtable(io, plantable(plan, style))
  return nothing
end
# Sorted so that the header comes first, then the values of each table, `_type` first
printtable(io::IO, table) = TOML.print(io, table; sorted = true, by = k -> (!(k in ("modality", "_type")), k))

"""
    loadPlan(file::Union{AbstractString, IO}, style::AbstractPlanStyle)

Load a plan from a TOML file written by [`savePlan`](@ref) for the modality of `style`. Types and functions are
looked up in the modules of the registry of the modality and their submodules, exported or not; types also in Julia's
`Base` and `Core`. No code is loaded from a file, and functions of links and function values come from the registered
modules only, since links are computed while loading. Values are read as the declared type of their property with
`StructUtils.lift` and the style.

The header is checked first. The version of the modality in the header never stops loading: a plan of any version, older
or newer than the installed one, is loaded as it is, and only types and properties that do not exist are passed, with
the version, to [`recovertype`](@ref AbstractImageReconstruction.recovertype) and
[`recoverproperty`](@ref AbstractImageReconstruction.recoverproperty) of the modality; one warning lists what they changed, and there is no
warning otherwise. Errors are [`PlanError`](@ref)s with the path of the property: an unknown property, an unknown type
or a type outside of the registered modules that no hook recovers, a value of the wrong type, a file of another
modality, a syntax newer than that of AbstractImageReconstruction, a missing header.
"""
function loadPlan(file::AbstractString, style::AbstractPlanStyle)
  return open(io -> loadPlan(io, style), file)
end
loadPlan(io::IO, style::AbstractPlanStyle) = loadplan(TOML.parse(io), style)

# Check the header of a file for the modality `m` and return the version of the modality in the file
function checkheader(dict::AbstractDict, m::AbstractModality)
  name = modalityname(m)
  if !haskey(dict, "modality") && !haskey(dict, "syntax")
    throw(PlanError("", "the file has no header (`modality`, `syntax`); plan files without a header were written " *
                        "by older versions of AbstractImageReconstruction and cannot be loaded"))
  end
  for k in ("modality", "syntax")
    haskey(dict, k) || throw(PlanError("", "the header of the file has no `$k`"))
  end
  dict["modality"] == name ||
    throw(PlanError("", "the file is a plan of modality `$(dict["modality"])`, not of `$name`"))
  syntax = dict["syntax"]
  (syntax isa Integer && syntax >= 1) || throw(PlanError("", "invalid syntax version `$syntax`"))
  syntax <= SYNTAX || throw(PlanError("", "the file has syntax $syntax, newer than syntax $SYNTAX of this version " *
                                          "of AbstractImageReconstruction; update AbstractImageReconstruction"))
  haskey(dict, "version") || return nothing
  version = dict["version"] isa String ? tryparse(VersionNumber, dict["version"]) : nothing
  isnothing(version) && throw(PlanError("", "invalid version `$(dict["version"])` of the modality $name"))
  return version
end

function loadplan(dict::AbstractDict, style::AbstractPlanStyle)
  version = checkheader(dict, modality(style))
  for k in keys(dict)
    k in FILE_KEYS || throw(PlanError("", "unknown entry `$k` in the file; entries: " *
                                          join(map(k -> "`$k`", FILE_KEYS), ", ")))
  end
  haskey(dict, "plan") || throw(PlanError("", "the file has no table `plan`"))
  ctx = PlanContext(style, version)
  plan = with(PLANCONTEXT => ctx) do
    plan = makeplan(ctx, dict["plan"])
    setlinks!(ctx, plan)
  end
  if haskey(dict, "caches")
    caches = dict["caches"]
    caches isa AbstractDict || throw(PlanError("", "`caches` is not a table"))
    for (name, n) in caches
      (n isa Integer && n >= 0) || throw(PlanError("", "the size of cache `$name` is not a nonnegative integer"))
      cachesize!(plan, Symbol(name), n)
    end
  end
  warnrecovered(ctx)
  return plan
end

function warnrecovered(ctx::PlanContext)
  isempty(ctx.recovered) && return nothing
  @warn "Recovered a plan of version $(something(ctx.version, "unknown")) of the modality " *
        "$(modalityname(ctx.modality)):\n" * join(map(r -> "  " * r, ctx.recovered), "\n")
end
