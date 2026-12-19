# Plan files: types and functions by name, values, plans and links, the header and migration, the TOML writer

export savePlan, loadPlan
@compat public renametype!, renameproperty!

# Version of the syntax of plan files of AbstractImageReconstruction
const SYNTAX = 1

const HEADER_KEYS = ("modality", "format", "syntax")
const FILE_KEYS = ("modality", "format", "syntax", "caches", "plan")

# Table with the order of its entries. Sections are tables printed under a header (plans); other tables are inline.
mutable struct TomlTable <: AbstractDict{String, Any}
  const keys::Vector{String}
  const vals::Vector{Any}
  section::Bool
end
TomlTable(; section::Bool = false) = TomlTable(String[], Any[], section)
Base.length(t::TomlTable) = length(t.keys)
Base.iterate(t::TomlTable, i = 1) = i > length(t.keys) ? nothing : (t.keys[i] => t.vals[i], i + 1)
function Base.get(t::TomlTable, k::AbstractString, default)
  i = findfirst(==(k), t.keys)
  return isnothing(i) ? default : t.vals[i]
end
Base.haskey(t::TomlTable, k::AbstractString) = k in t.keys
function Base.getindex(t::TomlTable, k::AbstractString)
  i = findfirst(==(k), t.keys)
  isnothing(i) && throw(KeyError(k))
  return t.vals[i]
end
function Base.setindex!(t::TomlTable, v, k::AbstractString)
  i = findfirst(==(k), t.keys)
  if isnothing(i)
    push!(t.keys, String(k))
    push!(t.vals, v)
  else
    t.vals[i] = v
  end
  return t
end

# State of saving or loading: the style, its modality, the registered modules, the path of the property, and the links
# found while loading
struct PlanContext
  style::AbstractPlanStyle
  modality::AbstractModality
  modules::Vector{Module}
  path::String
  links::Vector{Any}
end
PlanContext(style::AbstractPlanStyle) =
  PlanContext(style, modality(style), registeredmodules(style), "", Any[])
at(ctx::PlanContext, path::AbstractString) = PlanContext(ctx.style, ctx.modality, ctx.modules, String(path), ctx.links)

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

function rootmodule(mod::Module)
  while !(mod === Base || mod === Core) && parentmodule(mod) !== mod
    mod = parentmodule(mod)
  end
  return mod
end

# Whether `mod` is Base, Core or one of their submodules
function isbasemodule(mod::Module)
  while true
    (mod === Base || mod === Core) && return true
    parentmodule(mod) === mod && return false
    mod = parentmodule(mod)
  end
end

identstring(s::Symbol) = Base.isidentifier(s) ? string(s) : string("var\"", s, "\"")

# Modules in which names are looked up: the registered ones
lookupmodules(ctx::PlanContext) = ctx.modules

# Path of `mod` from a registered module, as names, or `nothing`
function registeredpath(ctx::PlanContext, mod::Module)
  steps = Symbol[]
  m = mod
  modules = lookupmodules(ctx)
  while true
    any(r -> r === m, modules) && return pushfirst!(reverse!(steps), nameof(m))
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
  if T isa Union
    return "Union{" * join(map(t -> typestring(ctx, t, path), Base.uniontypes(T)), ", ") * "}"
  elseif T === Union{}
    return "Union{}"
  elseif T isa UnionAll
    wrapper = Base.unwrap_unionall(T).name.wrapper
    wrapper === T || throw(cannotsave(path, "the type `$T` has free type parameters"))
    return wrappername(ctx, T, path)
  elseif T isa Core.TypeofVararg
    s = "Vararg{" * typestring(ctx, T.T, path)
    isdefined(T, :N) && (s *= ", " * paramstring(ctx, T.N, path))
    return s * "}"
  elseif T isa DataType
    if T <: Array && !(T.parameters[1] isa TypeVar) && T.parameters[2] in (1, 2)
      return (T.parameters[2] == 1 ? "Vector{" : "Matrix{") * paramstring(ctx, T.parameters[1], path) * "}"
    end
    name = wrappername(ctx, T.name.wrapper, path)
    isempty(T.parameters) && return T === T.name.wrapper ? name : name * "{}"
    return name * "{" * join(map(p -> paramstring(ctx, p, path), T.parameters), ", ") * "}"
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
  (p isa Type || p isa Core.TypeofVararg) && return typestring(ctx, p, path)
  p isa Bool && return string(p)
  p isa Int && return string(p)
  p isa Symbol && return repr(p)
  if p isa Tuple && all(x -> x isa Union{Symbol, Int, Bool}, p)
    return "(" * join(map(x -> paramstring(ctx, x, path), p), ", ") * (length(p) == 1 ? ",)" : ")")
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
    throw(cannotsave(path, "the function `$f` is a function of Julia's `$(rootmodule(mod))`; plan files name " *
                           "functions of the registered modules only, so that loading calls no other function"))
  end
  isnothing(steps) && throw(cannotsave(path, notregistered(ctx, "the function `$f`", mod)))
  return join(map(identstring, [steps; name]), ".")
end

function parsename(ctx::PlanContext, s::AbstractString, path::AbstractString)
  ex = try
    Meta.parse(s; raise = true)
  catch
    throw(PlanError(path, "`$s` is not a valid type or function name"))
  end
  return ex
end

# Type of the name `s` of a file
function parsetype(ctx::PlanContext, s::AbstractString, path::AbstractString)
  T = evaltype(ctx, parsename(ctx, s, path), s, path)
  (T isa Type || T isa Core.TypeofVararg) || throw(PlanError(path, "`$s` is not a type"))
  return T
end

# Function of the name `s` of a file
function parsefunction(ctx::PlanContext, s::AbstractString, path::AbstractString)
  ex = parsename(ctx, s, path)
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
  roots = Module[m for m in lookupmodules(ctx) if nameof(m) === first]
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
# Types of values
########################################################################################################################

# Whether the type of a value is saved with it: if its declared type `D` does not determine it
const TOML_NATIVE = Union{Bool, Int64, Float64, String}

function needstag(ctx::PlanContext, D, x, raw)
  x isa Type && return !(D isa Type && D <: Type)
  x isa Function && return !(D isa Type && D <: Function)
  raw isa TomlTable && raw.section && return false
  raw isa AbstractDict && (haskey(raw, "_type") || haskey(raw, "_value")) && return true
  return infertype(ctx, D, raw) !== typeof(x)
end

# The value `raw` with the type of `x`
function tagvalue(ctx::PlanContext, x, raw)
  name = x isa Type ? "Type" : x isa Function ? "Function" : typestring(ctx, typeof(x), ctx.path)
  table = TomlTable()
  table["_type"] = name
  if raw isa AbstractDict && !haskey(raw, "_type") && !haskey(raw, "_value")
    foreach(((k, v),) -> table[k] = v, raw)
  else
    table["_value"] = raw
  end
  return table
end

# Concrete type of a value read for the declared type `D` from `raw` without a saved type, or `nothing` if the file
# must give it. Types and functions are read by name.
function infertype(ctx::PlanContext, D, raw)
  D isa Type || return nothing
  D === Union{} && return nothing
  D <: Type && return D
  D <: Function && return D
  isconcretetype(D) && return D
  if raw isa AbstractDict
    isempty(raw) && Nothing <: D && return Nothing
    if length(raw) == 2 && haskey(raw, "size") && haskey(raw, "data") && raw["size"] isa AbstractVector
      E = elementbound(D)
      if !isnothing(E) && isconcretetype(E)
        A = Array{E, length(raw["size"])}
        A <: D && return A
      end
    end
    B = boundtype(D)
    return !isnothing(B) && isconcretetype(B) && !(B <: AbstractArray) ? B : nothing
  end
  raw isa TOML_NATIVE && typeof(raw) <: D && return typeof(raw)
  raw isa AbstractVector || return nothing
  if D <: Tuple
    types = Any[]
    for (i, r) in enumerate(raw)
      t = elementtype(ctx, tupleelementbound(D, i), r)
      isnothing(t) && return nothing
      push!(types, t)
    end
    T = Tuple{types...}
    return T <: D ? T : nothing
  end
  E = elementbound(D)
  isnothing(E) && return nothing
  # With an abstract element bound: the type of native elements if they share one, else the bound
  if !(isconcretetype(E) || (E isa Type && E <: Type)) && !isempty(raw) && all(r -> r isa TOML_NATIVE, raw)
    types = unique!(Any[elementtype(ctx, E, r) for r in raw])
    length(types) == 1 && !isnothing(types[1]) && (E = types[1])
  end
  V = Vector{E}
  return V <: D ? V : nothing
end

# The type `D` with its type parameters set to their upper bounds, or `nothing`
function boundtype(D)
  D isa UnionAll || return nothing
  T = D
  try
    while T isa UnionAll
      T = T{T.var.ub}
    end
  catch
    return nothing
  end
  return T
end

# Type of an element: its saved type, or the type inferred from its declared type
function elementtype(ctx::PlanContext, E, raw)
  if raw isa AbstractDict && haskey(raw, "_type")
    raw isa TomlTable && raw.section && return nothing
    name = raw["_type"]
    name isa String || return nothing
    (name == "Type" || name == "Function") && return nothing
    T = try
      parsetype(ctx, name, ctx.path)
    catch
      return nothing
    end
    return T <: E ? T : nothing
  end
  return infertype(ctx, E, raw)
end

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

########################################################################################################################
# Lowering values
########################################################################################################################

"""
    StructUtils.lower(style::AbstractPlanStyle, x)

Lower the value `x` for a plan file with `style`. Methods that a caller's style does not define fall back to its
modality, and those of a modality to the defaults of AbstractImageReconstruction: numbers, strings, symbols, enums,
types and functions with a name, ranges, tuples, named tuples, `nothing`, arrays, parameters and algorithms, and structs
of the registered modules. A method returns strings, numbers, booleans, vectors and dictionaries with string keys, or
values that are lowered again.
"""
StructUtils.lower(style::AbstractPlanStyle, x) = StructUtils.lower(modality(style), x)
StructUtils.lower(m::AbstractModality, x) = defaultlower(plancontext(m), x)

# Lowered value of `x` for a property or field of declared type `D`, with its type if `D` does not determine it
function lowervalue(ctx::PlanContext, x, D)
  raw = lowerraw(ctx, x)
  return needstag(ctx, D, x, raw) ? tagvalue(ctx, x, raw) : raw
end

function lowerraw(ctx::PlanContext, x)
  x isa RecoPlan && return lowerplan(ctx, x)
  x isa PlanTarget && return lowerplan(ctx, toPlan(x))
  ismissing(x) && throw(cannotsave(ctx.path, "`missing` cannot be saved as part of a value"))
  raw = with(() -> StructUtils.lower(ctx.style, x), PLANCONTEXT => ctx)
  raw === x && !(x isa TOML_NATIVE) && return defaultlower(ctx, x)
  return tomlvalue(ctx, raw)
end

# A lowered value as TOML: the result of a `lower` method may contain values that are lowered again
tomlvalue(ctx::PlanContext, raw::TOML_NATIVE) = raw
tomlvalue(ctx::PlanContext, raw::TomlTable) = raw
tomlvalue(ctx::PlanContext, raw::AbstractString) = String(raw)
# Entries of a `Dict` are written sorted by key, those of other dictionaries in their order
function tomlvalue(ctx::PlanContext, raw::AbstractDict)
  table = TomlTable()
  entries = [string(k) => v for (k, v) in raw]
  raw isa Dict && sort!(entries; by = first)
  for (k, v) in entries
    table[k] = tomlvalue(ctx, v)
  end
  return table
end
tomlvalue(ctx::PlanContext, raw::Vector) = Any[tomlvalue(ctx, v) for v in raw]
tomlvalue(ctx::PlanContext, raw) = lowerraw(ctx, raw)

function defaultlower(ctx::PlanContext, x)
  path = ctx.path
  if x isa Nothing
    return TomlTable()
  elseif x isa Bool
    return x
  elseif x isa Integer
    return try
      Int64(x)
    catch
      throw(cannotsave(path, "the integer $x does not fit into a 64-bit integer of TOML"))
    end
  elseif x isa Union{Float16, Float32, Float64}
    return Float64(x)
  elseif x isa Rational
    table = TomlTable()
    table["num"] = lowervalue(ctx, numerator(x), typeof(numerator(x)))
    table["den"] = lowervalue(ctx, denominator(x), typeof(denominator(x)))
    return table
  elseif x isa Complex
    table = TomlTable()
    table["re"] = lowervalue(ctx, real(x), typeof(real(x)))
    table["im"] = lowervalue(ctx, imag(x), typeof(imag(x)))
    return table
  elseif x isa AbstractString
    return String(x)
  elseif x isa Symbol
    return string(x)
  elseif x isa Enum
    return string(Symbol(x))
  elseif x isa Type
    return typestring(ctx, x, path)
  elseif x isa Function
    return functionstring(ctx, x, path)
  elseif x isa AbstractRange
    return lowerrange(ctx, x)
  elseif x isa Tuple
    return Any[lowervalue(ctx, x[i], fieldtype(typeof(x), i)) for i in 1:length(x)]
  elseif x isa NamedTuple
    table = TomlTable()
    for (i, k) in enumerate(keys(x))
      table[string(k)] = lowervalue(ctx, x[i], fieldtype(typeof(x), i))
    end
    return table
  elseif x isa Array
    for i in eachindex(x)
      isassigned(x, i) || throw(cannotsave(path, "the array has undefined entries"))
    end
    data = Any[lowervalue(ctx, x[i], eltype(x)) for i in eachindex(x)]
    ndims(x) == 1 && return data
    table = TomlTable()
    table["size"] = Any[size(x)...]
    table["data"] = data
    return table
  elseif x isa AbstractArray
    throw(cannotsave(path, "an array of type $(typeof(x)) cannot be saved; save an `Array` or define " *
                           "`StructUtils.lower(::$(typeof(ctx.modality)), x::$(nameof(typeof(x))))`"))
  elseif isstructtype(typeof(x)) && !isbasemodule(parentmodule(typeof(x))) &&
         !isnothing(registeredpath(ctx, parentmodule(typeof(x))))
    T = typeof(x)
    table = TomlTable()
    for i in 1:fieldcount(T)
      isdefined(x, i) || throw(cannotsave(path, "field `$(fieldname(T, i))` of the $(nameof(T)) is undefined"))
      table[string(fieldname(T, i))] = lowervalue(ctx, getfield(x, i), fieldtype(T, i))
    end
    return table
  end
  T = typeof(x)
  reason = isbasemodule(parentmodule(T)) || !isstructtype(T) ? "" :
    "; " * notregistered(ctx, "the type `$(nameof(T))`", parentmodule(T))
  throw(cannotsave(path, "a value of type $T cannot be saved$reason; define " *
                         "`StructUtils.lower(::$(typeof(ctx.modality)), x::$(nameof(T)))` and `StructUtils.lift`"))
end

function lowerrange(ctx::PlanContext, x::AbstractRange)
  E = eltype(x)
  table = TomlTable()
  if x isa AbstractUnitRange
    table["start"] = lowervalue(ctx, first(x), E)
    table["stop"] = lowervalue(ctx, last(x), E)
  elseif x isa OrdinalRange
    table["start"] = lowervalue(ctx, first(x), E)
    table["step"] = lowervalue(ctx, step(x), typeof(step(x)))
    table["stop"] = lowervalue(ctx, last(x), E)
  else
    table["start"] = lowervalue(ctx, first(x), E)
    table["stop"] = lowervalue(ctx, last(x), E)
    table["length"] = length(x)
  end
  return table
end

# Table of a plan: its type, its set values and its links
function lowerplan(ctx::PlanContext, plan::RecoPlan{T}) where {T}
  table = TomlTable(; section = true)
  table["_type"] = typestring(ctx, T, ctx.path)
  links = TomlTable()
  for name in propertynames(plan)
    prop = properties(plan)[name]
    path = joinpathname(ctx.path, name)
    set = prop.set
    if set isa RecoPlan
      table[string(name)] = lowerplan(at(ctx, path), set)
    elseif containsplans(set)
      E = something(elementbound(type(plan, name)), Any)
      table[string(name)] = Any[v isa RecoPlan ? lowerplan(at(ctx, joinpathindex(path, i)), v) :
                                lowervalue(at(ctx, path), v, E) for (i, v) in enumerate(set)]
    elseif !ismissing(set)
      table[string(name)] = lowervalue(at(ctx, path), set, type(plan, name))
    end
    if !isnothing(prop.link)
      link = TomlTable()
      link["fn"] = functionstring(ctx, prop.link.fn, path)
      link["sources"] = Any[sourcestring(s) for s in prop.link.sources]
      links[string(name)] = link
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
# Lifting values
########################################################################################################################

"""
    StructUtils.lift(style::AbstractPlanStyle, ::Type{T}, source)

Lift the value of type `T` from the parsed TOML `source` of a plan file with `style`, and return the value and a
state, as `StructUtils.lift` does: `(value, source)`. `T` is the declared type of the property, or the type saved with
the value. Methods that a caller's style does not define fall back to its modality, and those of a modality to the
defaults of AbstractImageReconstruction, see [`StructUtils.lower`](@ref StructUtils.lower(::AbstractPlanStyle, ::Any)).
"""
StructUtils.lift(style::AbstractPlanStyle, ::Type{T}, source) where {T} = StructUtils.lift(modality(style), T, source)
StructUtils.lift(m::AbstractModality, ::Type{T}, source) where {T} = (defaultlift(plancontext(m), T, source), source)
StructUtils.lift(style::AbstractPlanStyle, ::Type{A}, source) where {T, A <: AbstractArray{T, 0}} =
  StructUtils.lift(modality(style), A, source)
StructUtils.lift(m::AbstractModality, ::Type{A}, source) where {T, A <: AbstractArray{T, 0}} =
  (defaultlift(plancontext(m), A, source), source)

describe(raw::AbstractDict) = "a table"
describe(raw::AbstractVector) = "an array"
describe(raw::AbstractString) = "the string \"$raw\""
describe(raw) = "the value $(repr(raw))"

# Type of a value and the TOML it is read from: the saved type or the type the declared type determines
function valuetype(ctx::PlanContext, D, raw)
  path = ctx.path
  if raw isa AbstractDict && haskey(raw, "_type")
    name = raw["_type"]
    name isa String || throw(PlanError(path, "`_type` is not a string"))
    T = name == "Type" ? Type : name == "Function" ? Function : parsetype(ctx, name, path)
    if D isa Type && typeintersect(T, D) === Union{}
      throw(PlanError(path, "a value of type $T does not fit the declared type $D"))
    end
    T isa Type && T <: PlanTarget && return T, raw
    if length(raw) == 2 && haskey(raw, "_value")
      return T, raw["_value"]
    end
    payload = Dict{String, Any}(k => v for (k, v) in raw if k != "_type")
    return T, payload
  end
  T = infertype(ctx, D, raw)
  if isnothing(T)
    throw(PlanError(path, "the declared type $D does not determine the type of $(describe(raw)), and the file " *
                          "gives no `_type`"))
  end
  return T, raw
end

# Value of a property or field of declared type `D` read from `raw`. In a plan, plans stay plans; in other values,
# they are built.
function liftvalue(ctx::PlanContext, D, raw; inplan::Bool = false)
  T, payload = valuetype(ctx, D, raw)
  if T isa Type && T <: PlanTarget
    inplan && return makeplan(ctx, raw)
    # A plan in another value is built at once, with its links
    sub = PlanContext(ctx.style, ctx.modality, ctx.modules, ctx.path, Any[])
    return build(setlinks!(sub, makeplan(sub, raw)))
  end
  result = try
    with(() -> StructUtils.lift(ctx.style, T, payload), PLANCONTEXT => ctx)
  catch err
    err isa PlanError && rethrow()
    throw(PlanError(ctx.path, err))
  end
  if !(result isa Tuple && length(result) == 2)
    throw(PlanError(ctx.path, "`StructUtils.lift(::$(typeof(ctx.style)), ::Type{$T}, source)` returned no tuple " *
                              "of the value and a state"))
  end
  value = first(result)
  value isa T || throw(PlanError(ctx.path, "the value read for type $T is of type $(typeof(value))"))
  return value
end

function defaultlift(ctx::PlanContext, ::Type{T}, raw) where {T}
  path = ctx.path
  wrong(expected) = PlanError(path, "expected $expected for a value of type $T, found $(describe(raw))")
  if T === Nothing
    raw isa AbstractDict && isempty(raw) && return nothing
    throw(wrong("an empty table"))
  elseif T <: Type
    raw isa AbstractString || throw(wrong("a type name"))
    return parsetype(ctx, raw, path)
  elseif T <: Function
    raw isa AbstractString || throw(wrong("a function name"))
    return parsefunction(ctx, raw, path)
  elseif T === Bool
    raw isa Bool || throw(wrong("a boolean"))
    return raw
  elseif T <: Integer
    (raw isa Integer && !(raw isa Bool)) || throw(wrong("an integer"))
    return try
      convert(T, raw)
    catch
      throw(PlanError(path, "the integer $raw does not fit into type $T"))
    end
  elseif T <: AbstractFloat
    (raw isa Real && !(raw isa Bool)) || throw(wrong("a number"))
    return convert(T, raw)
  elseif T <: Rational
    (raw isa AbstractDict && haskey(raw, "num") && haskey(raw, "den") && length(raw) == 2) ||
      throw(wrong("a table with `num` and `den`"))
    R = isconcretetype(T) ? T.parameters[1] : Int64
    den = liftvalue(ctx, R, raw["den"])
    iszero(den) && throw(PlanError(path, "the denominator of a rational is zero"))
    return T(liftvalue(ctx, R, raw["num"]), den)
  elseif T <: Complex
    (raw isa AbstractDict && haskey(raw, "re") && haskey(raw, "im") && length(raw) == 2) ||
      throw(wrong("a table with `re` and `im`"))
    R = isconcretetype(T) ? T.parameters[1] : Float64
    return T(liftvalue(ctx, R, raw["re"]), liftvalue(ctx, R, raw["im"]))
  elseif T <: AbstractString
    raw isa AbstractString || throw(wrong("a string"))
    return convert(T, raw)
  elseif T === Symbol
    raw isa AbstractString || throw(wrong("a string"))
    return Symbol(raw)
  elseif T <: Enum
    raw isa AbstractString || throw(wrong("the name of a value"))
    for (k, v) in Base.Enums.namemap(T)
      v === Symbol(raw) && return T(k)
    end
    throw(PlanError(path, "`$raw` is not a value of $T; values: " *
                          join(map(v -> "`$v`", collect(values(Base.Enums.namemap(T)))), ", ")))
  elseif T <: AbstractRange
    return liftrange(ctx, T, raw)
  elseif T <: Tuple
    raw isa AbstractVector || throw(wrong("an array"))
    isconcretetype(T) || throw(PlanError(path, "cannot read a value of the abstract type $T"))
    length(raw) == fieldcount(T) || throw(wrong("an array of $(fieldcount(T)) entries"))
    return T(Tuple(liftvalue(ctx, fieldtype(T, i), raw[i]) for i in 1:fieldcount(T)))
  elseif T <: NamedTuple
    raw isa AbstractDict || throw(wrong("a table"))
    isconcretetype(T) || throw(PlanError(path, "cannot read a value of the abstract type $T"))
    names = fieldnames(T)
    Set(keys(raw)) == Set(map(string, names)) ||
      throw(wrong("a table with the keys " * join(map(n -> "`$n`", names), ", ")))
    return T(Tuple(liftvalue(ctx, fieldtype(T, i), raw[string(n)]) for (i, n) in enumerate(names)))
  elseif T <: Array
    isconcretetype(T) || throw(PlanError(path, "cannot read a value of the abstract type $T"))
    E = eltype(T)
    if ndims(T) == 1
      raw isa AbstractVector || throw(wrong("an array"))
      result = Vector{E}(undef, length(raw))
      for (i, r) in enumerate(raw)
        result[i] = liftvalue(ctx, E, r)
      end
      return result
    end
    (raw isa AbstractDict && haskey(raw, "size") && haskey(raw, "data") && raw["size"] isa AbstractVector &&
     raw["data"] isa AbstractVector) || throw(wrong("a table with `size` and `data`"))
    dims = Tuple(Int.(raw["size"]))
    length(dims) == ndims(T) || throw(wrong("an array with $(ndims(T)) dimensions"))
    prod(dims) == length(raw["data"]) || throw(PlanError(path, "the data of the array do not fit its size $dims"))
    result = Array{E}(undef, dims...)
    for (i, r) in enumerate(raw["data"])
      result[i] = liftvalue(ctx, E, r)
    end
    return result
  elseif T <: PlanTarget
    raw isa AbstractDict || throw(wrong("a table"))
    sub = PlanContext(ctx.style, ctx.modality, ctx.modules, path, Any[])
    return build(setlinks!(sub, makeplan(sub, raw)))
  elseif isconcretetype(T) && isstructtype(T) && !isbasemodule(parentmodule(T)) &&
         !isnothing(registeredpath(ctx, parentmodule(T)))
    raw isa AbstractDict || throw(wrong("a table"))
    names = fieldnames(T)
    for k in keys(raw)
      k in map(string, names) || throw(PlanError(path, "`$k` is not a field of $T; fields: " *
                                                       join(map(n -> "`$n`", names), ", ")))
    end
    args = map(enumerate(names)) do (i, n)
      haskey(raw, string(n)) || throw(PlanError(path, "field `$n` of $T is missing"))
      liftvalue(ctx, fieldtype(T, i), raw[string(n)])
    end
    return construct(ctx, T, args)
  end
  throw(PlanError(path, "cannot read a value of type $T; define " *
                        "`StructUtils.lift(::$(typeof(ctx.modality)), ::Type{$(nameof(T))}, source)`"))
end

# A struct from its fields in order: with the concrete type, else with the type without parameters
function construct(ctx::PlanContext, ::Type{T}, args) where {T}
  value = try
    T(args...)
  catch err
    err isa MethodError || throw(PlanError(ctx.path, err))
    try
      Base.unwrap_unionall(T).name.wrapper(args...)
    catch err
      throw(PlanError(ctx.path, err))
    end
  end
  value isa T || throw(PlanError(ctx.path, "the constructor of $T returned a value of type $(typeof(value))"))
  return value
end

function liftrange(ctx::PlanContext, ::Type{T}, raw) where {T}
  path = ctx.path
  isconcretetype(T) || throw(PlanError(path, "cannot read a value of the abstract type $T"))
  raw isa AbstractDict || throw(PlanError(path, "expected a table for a range of type $T, found $(describe(raw))"))
  E = eltype(T)
  entry(name, D) = haskey(raw, name) ? liftvalue(ctx, D, raw[name]) :
    throw(PlanError(path, "`$name` of the range of type $T is missing"))
  if T <: Base.OneTo
    isone(entry("start", E)) || throw(PlanError(path, "a range of type $T starts at 1"))
    return T(entry("stop", E))
  elseif T <: AbstractUnitRange
    return T(entry("start", E), entry("stop", E))
  elseif T <: OrdinalRange
    return T(entry("start", E), entry("step", fieldtype(T, :step)), entry("stop", E))
  elseif T <: LinRange
    return T(entry("start", E), entry("stop", E), entry("length", Int))
  end
  return convert(T, range(entry("start", E), entry("stop", E); length = entry("length", Int)))
end

########################################################################################################################
# Plans
########################################################################################################################

# Plan of a table of a file; links are collected and set once the tree is complete
function makeplan(ctx::PlanContext, dict)
  path = ctx.path
  dict isa AbstractDict || throw(PlanError(path, "expected a table for a plan, found $(describe(dict))"))
  haskey(dict, "_type") || throw(PlanError(path, "the plan has no `_type`"))
  name = dict["_type"]
  name isa String || throw(PlanError(path, "`_type` is not a string"))
  T = parsetype(ctx, name, path)
  (T isa Type && T <: PlanTarget) ||
    throw(PlanError(path, "`$name` is not a type of parameters or of an algorithm"))
  plan = emptyplan(T)
  available = propertynames(plan)
  for k in keys(dict)
    k in ("_type", "_links") && continue
    if !(Symbol(k) in available)
      names = rankednames(Symbol(k), collect(available))
      throw(PlanError(joinpathname(path, k), "property `$k` does not exist in RecoPlan{$(nameof(T))}" *
                                             availabletext(names), String.(names)))
    end
  end
  for name in available
    key = string(name)
    haskey(dict, key) || continue
    ppath = joinpathname(path, name)
    value = readproperty(at(ctx, ppath), plan, name, dict[key])
    try
      setproperty!(plan, name, value)
    catch err
      err isa PlanError || rethrow()
      throw(PlanError(ppath, err.cause, err.names))
    end
  end
  if haskey(dict, "_links")
    links = dict["_links"]
    links isa AbstractDict || throw(PlanError(joinpathname(path, "_links"), "`_links` is not a table"))
    for (k, link) in links
      if !(Symbol(k) in available)
        names = rankednames(Symbol(k), collect(available))
        throw(PlanError(joinpathname(path, k), "the link names property `$k`, which does not exist in " *
                                               "RecoPlan{$(nameof(T))}" * availabletext(names), String.(names)))
      end
      push!(ctx.links, (plan, Symbol(k), link, joinpathname(path, k)))
    end
  end
  return plan
end

function readproperty(ctx::PlanContext, plan::RecoPlan, name::Symbol, raw)
  D = type(plan, name)
  if raw isa AbstractVector && any(isplantable(ctx), raw)
    E = something(elementbound(D), Any)
    return [isplantable(ctx)(r) ? makeplan(at(ctx, joinpathindex(ctx.path, i)), r) :
            liftvalue(ctx, E, r; inplan = true) for (i, r) in enumerate(raw)]
  end
  return liftvalue(ctx, D, raw; inplan = true)
end

isplantable(ctx::PlanContext) = raw -> raw isa AbstractDict && haskey(raw, "_type") && raw["_type"] isa String &&
  raw["_type"] != "Type" && raw["_type"] != "Function" && planname(ctx, raw["_type"])
function planname(ctx::PlanContext, name::AbstractString)
  T = try
    parsetype(ctx, name, ctx.path)
  catch
    return false
  end
  return T isa Type && T <: PlanTarget
end

function setlinks!(ctx::PlanContext, plan::RecoPlan)
  for (target, name, link, path) in ctx.links
    (link isa AbstractDict && haskey(link, "fn") && haskey(link, "sources")) ||
      throw(PlanError(path, "a link is a table with `fn` and `sources`"))
    (link["fn"] isa String && link["sources"] isa AbstractVector && all(s -> s isa String, link["sources"])) ||
      throw(PlanError(path, "`fn` of a link is a function name and `sources` a list of paths"))
    isempty(link["sources"]) && throw(PlanError(path, "the link has no sources"))
    fn = parsefunction(ctx, link["fn"], path)
    sources = SourcePath[parsesource(s, path) for s in link["sources"]]
    properties(target)[name].link = PlanLink(fn, sources)
  end
  update!(plan) do changes
    append!(changes.recompute, linkedproperties(plan))
  end
  return plan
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
  table = TomlTable(; section = true)
  table["modality"] = modalityname(m)
  table["format"] = formatversion(m)
  table["syntax"] = SYNTAX
  store = cachestore(plan)
  sizes = lock(() -> copy(store.sizes), store.lock)
  if !isempty(sizes)
    caches = TomlTable(; section = true)
    for name in sort!(collect(keys(sizes)); by = string)
      caches[string(name)] = sizes[name]
    end
    table["caches"] = caches
  end
  table["plan"] = with(() -> lowerplan(ctx, plan), PLANCONTEXT => ctx)
  return table
end

"""
    savePlan(file::Union{AbstractString, IO}, plan::RecoPlan, style::AbstractPlanStyle = modality of the plan)

Save `plan` as a TOML file for the modality of `style`. Without a style, the modality is that of the first algorithm
from `plan` up to its root, see [`modality`](@ref AbstractImageReconstruction.modality).

```toml
modality = "Radon"
format = 1          # of the modality (formatversion)
syntax = 1          # of AbstractImageReconstruction

[plan]
_type = "OurRadonReco.DirectRadonAlgorithm"

[plan.pre]
_type = "OurRadonReco.RadonPreprocessingParameters"
frames = [1, 2, 3]
_links.numAverages = { fn = "OurRadonReco.framecount", sources = ["frames"] }
```

- Plans are tables with their type under `_type`: the module path from a registered module and the name, see
  [`PlanRegistry`](@ref). Missing properties are not written.
- A derived property is saved as its link, a set property with a link as its value and its link. A link has the name
  of its function, which must be a named function of a registered module (functions of `Base` only if `Base` is
  registered), and the paths of its sources relative to the plan (`^` for the parent: `"^.sf"`).
- The sizes set with [`cachesize!`](@ref) on the plan store are saved in the table `caches`.
- Values are saved with `StructUtils.lower` and the style, see [`AbstractPlanStyle`](@ref). If the declared type of
  the property does not determine the type of the value, the type is saved with it.

A value that cannot be saved, such as an operator, a closure or an array of a device type, is an `ArgumentError` that
names the property. Nothing is written to a file then. Return `nothing`.
"""
function savePlan(file::AbstractString, plan::RecoPlan, style::AbstractPlanStyle = planmodality(plan))
  text = sprint(io -> savePlan(io, plan, style))
  write(file, text)
  return nothing
end
function savePlan(io::IO, plan::RecoPlan, style::AbstractPlanStyle = planmodality(plan))
  printtoml(io, plantable(plan, style))
  return nothing
end

"""
    loadPlan(file::Union{AbstractString, IO}, style::AbstractPlanStyle)

Load a plan from a TOML file written by [`savePlan`](@ref) for the modality of `style`. Types and functions are
looked up in the modules of the registry of the modality and their submodules, exported or not; types also in Julia's
`Base` and `Core`. No code is loaded from a file, and functions of links and function values come from the registered
modules only, since links are computed while loading. Structs are built with their constructors only if their module
is registered. Values are read as the declared type of their property, or as the type saved with them, with
`StructUtils.lift` and the style.

The header is checked first. A file of an older format of the modality is changed with
[`migrate`](@ref AbstractImageReconstruction.migrate), one format after the other. Errors are
[`PlanError`](@ref)s with the path of the property: an unknown property, an unknown type or a type outside of
the registered modules, a value of the wrong type, a file of another modality, a format or syntax newer than the
package, a missing header.
"""
function loadPlan(file::AbstractString, style::AbstractPlanStyle)
  return open(io -> loadPlan(io, style), file)
end
loadPlan(io::IO, style::AbstractPlanStyle) = loadplan(TOML.parse(io), style)

function checkheader(dict::AbstractDict, m::AbstractModality)
  name = modalityname(m)
  if !any(k -> haskey(dict, k), HEADER_KEYS)
    throw(PlanError("", "the file has no header (`modality`, `format`, `syntax`); plan files without a header " *
                        "were written by older versions of AbstractImageReconstruction and cannot be loaded"))
  end
  for k in HEADER_KEYS
    haskey(dict, k) || throw(PlanError("", "the header of the file has no `$k`"))
  end
  dict["modality"] == name ||
    throw(PlanError("", "the file is a plan of modality `$(dict["modality"])`, not of `$name`"))
  syntax = dict["syntax"]
  (syntax isa Integer && syntax >= 1) || throw(PlanError("", "invalid syntax version `$syntax`"))
  syntax <= SYNTAX || throw(PlanError("", "the file has syntax $syntax, newer than syntax $SYNTAX of this version " *
                                          "of AbstractImageReconstruction; update AbstractImageReconstruction"))
  format = dict["format"]
  (format isa Integer && format >= 1) || throw(PlanError("", "invalid format version `$format`"))
  current = formatversion(m)
  format <= current || throw(PlanError("", "the file has format $format, newer than format $current of $name; " *
                                           "update the package of the modality"))
  return format
end

function loadplan(dict::AbstractDict, style::AbstractPlanStyle)
  m = modality(style)
  format = checkheader(dict, m)
  for n in format:formatversion(m) - 1
    dict = migrate(m, Val(n), dict)
    dict isa AbstractDict || throw(PlanError("", "`migrate` from format $n of $(modalityname(m)) returned no table"))
    dict["format"] = n + 1
  end
  for k in keys(dict)
    k in FILE_KEYS || throw(PlanError("", "unknown entry `$k` in the file; entries: " *
                                          join(map(k -> "`$k`", FILE_KEYS), ", ")))
  end
  haskey(dict, "plan") || throw(PlanError("", "the file has no table `plan`"))
  ctx = PlanContext(style)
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
  return plan
end

########################################################################################################################
# Migration helpers
########################################################################################################################

function foreachtable(f, x)
  if x isa AbstractDict
    f(x)
    foreach(v -> foreachtable(f, v), values(x))
  elseif x isa AbstractVector
    foreach(v -> foreachtable(f, v), x)
  end
  return nothing
end

function replacename(s::AbstractString, old::AbstractString, new::AbstractString)
  return replace(s, Regex("(?<![\\w.\"])" * replace(old, r"([\\^$.|?*+()\[\]{}])" => s"\\\1") * "(?![\\w\"])") => new)
end

"""
    renametype!(dict, old => new)

Rename the type, function or module `old` to `new` in the parsed TOML `dict` of a plan file, for use in
[`migrate`](@ref AbstractImageReconstruction.migrate). Names are written as in files, such as
`"OurRadonReco.OldParameters"`. The name is changed wherever it occurs as a whole name in a string of the file: in
`_type` entries, also as a parameter of another type (`"Vector{OurRadonReco.OldParameters}"`), in the functions of
links, and in the string values of properties that hold a type or a function. The paths of link sources are not
changed. Return `dict`.
"""
function renametype!(dict::AbstractDict, (old, new)::Pair{<:AbstractString, <:AbstractString})
  rename(v) = v isa AbstractString ? replacename(v, old, new) : v
  foreachtable(dict) do table
    for (k, v) in collect(table)
      if v isa AbstractString
        table[k] = rename(v)
      elseif v isa AbstractVector && k != "sources"
        table[k] = map(rename, v)
      end
    end
  end
  return dict
end

"""
    renameproperty!(dict, type, old => new)

Rename the property `old` of the plans of type `type` (a name as in files, such as `"OurRadonReco.RadonParameters"`)
to `new` in the parsed TOML `dict` of a plan file, for use in [`migrate`](@ref AbstractImageReconstruction.migrate).
The value and the link of the property are renamed; sources of links that name the property are not changed. Return
`dict`.
"""
function renameproperty!(dict::AbstractDict, type::AbstractString, (old, new)::Pair{<:AbstractString, <:AbstractString})
  foreachtable(dict) do table
    name = get(table, "_type", nothing)
    name isa AbstractString && first(split(name, '{')) == type || return
    haskey(table, old) && (table[new] = pop!(table, old))
    links = get(table, "_links", nothing)
    links isa AbstractDict && haskey(links, old) && (links[new] = pop!(links, old))
  end
  return dict
end

########################################################################################################################
# TOML writer
########################################################################################################################

issection(v) = v isa TomlTable && v.section
isarrayofsections(v) = v isa AbstractVector && !isempty(v) && all(issection, v)

function printtoml(io::IO, table::TomlTable)
  printentries(io, table, String[])
  return nothing
end

function printentries(io::IO, table::AbstractDict, keys::Vector{String})
  deferred = Pair{String, Any}[]
  for (k, v) in table
    if issection(v) || isarrayofsections(v)
      push!(deferred, k => v)
    elseif k == "_links" && v isa AbstractDict
      for (name, link) in v
        printkey(io, k)
        print(io, ".")
        printkey(io, name)
        print(io, " = ")
        printinline(io, link)
        println(io)
      end
    else
      printkey(io, k)
      print(io, " = ")
      printinline(io, v)
      println(io)
    end
  end
  for (k, v) in deferred
    sub = [keys; k]
    if issection(v)
      println(io)
      print(io, "[")
      printkeys(io, sub)
      println(io, "]")
      printentries(io, v, sub)
    else
      for t in v
        println(io)
        print(io, "[[")
        printkeys(io, sub)
        println(io, "]]")
        printentries(io, t, sub)
      end
    end
  end
  return nothing
end

function printkeys(io::IO, keys::Vector{String})
  for (i, k) in enumerate(keys)
    i > 1 && print(io, ".")
    printkey(io, k)
  end
end

isbarekey(k::AbstractString) =
  !isempty(k) && all(c -> isascii(c) && (isletter(c) || isdigit(c) || c == '_' || c == '-'), k)
printkey(io::IO, k::AbstractString) = isbarekey(k) ? print(io, k) : printstring(io, k)

function printstring(io::IO, s::AbstractString)
  print(io, '"')
  for c in s
    if c == '"'
      print(io, "\\\"")
    elseif c == '\\'
      print(io, "\\\\")
    elseif c == '\n'
      print(io, "\\n")
    elseif c == '\t'
      print(io, "\\t")
    elseif c == '\r'
      print(io, "\\r")
    elseif c == '\b'
      print(io, "\\b")
    elseif c == '\f'
      print(io, "\\f")
    elseif iscntrl(c)
      print(io, "\\u", string(UInt32(c); base = 16, pad = 4))
    else
      print(io, c)
    end
  end
  print(io, '"')
end

printinline(io::IO, v::AbstractString) = printstring(io, v)
printinline(io::IO, v::Bool) = print(io, v ? "true" : "false")
printinline(io::IO, v::Integer) = print(io, Int64(v))
function printinline(io::IO, v::AbstractFloat)
  v = Float64(v)
  if isnan(v)
    print(io, "nan")
  elseif isinf(v)
    print(io, v > 0 ? "inf" : "-inf")
  else
    print(io, v)
  end
end
function printinline(io::IO, v::AbstractVector)
  print(io, "[")
  for (i, x) in enumerate(v)
    i > 1 && print(io, ", ")
    printinline(io, x)
  end
  print(io, "]")
end
function printinline(io::IO, v::AbstractDict)
  if isempty(v)
    print(io, "{}")
    return
  end
  print(io, "{ ")
  for (i, (k, x)) in enumerate(v)
    i > 1 && print(io, ", ")
    printkey(io, k)
    print(io, " = ")
    printinline(io, x)
  end
  print(io, " }")
end
