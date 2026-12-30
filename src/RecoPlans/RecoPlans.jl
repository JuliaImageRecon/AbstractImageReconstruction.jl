export AbstractRecoPlan, RecoPlan
# Types that a plan describes: parameters and algorithms are nodes of a plan tree
const PlanTarget = Union{AbstractImageReconstructionParameters, AbstractImageReconstructionAlgorithm}
abstract type AbstractRecoPlan{T<:PlanTarget} end

include("Errors.jl")

# A step of a path: a property name or the index of a vector entry
const PathStep = Union{Symbol, Int}

# Path of a source of a link, relative to the plan of the linked property: `up` parents up, then the steps of `down`
# down. The last step is the name of the source property.
struct SourcePath
  up::Int
  down::Vector{PathStep}
end

# A link of a property: the function and the paths of its sources
struct PlanLink
  fn::Any
  sources::Vector{SourcePath}
end

# State of a property. Its value is the set value or, if there is none, the value derived by its link, or `missing`.
# The `Observable` takes the value once a change of the tree is complete, see `update!`.
mutable struct PlanProperty
  const observable::Observable{Any}
  value::Any
  set::Any
  link::Union{Nothing, PlanLink}
end
PlanProperty() = PlanProperty(Observable{Any}(missing), missing, missing, nothing)

"""
    RecoPlan{T <: Union{AbstractImageReconstructionParameters, AbstractImageReconstructionAlgorithm}}

Configuration template for an image reconstruction algorithm or parameters of type `T`. A `RecoPlan{T}` has the
properties of `T`, in the order of its fields and without fields starting with `_`, with the type checks of `T`. Nested
algorithms and parameters are again `RecoPlan`s, also as entries of vectors, and form a tree: a plan has a `parent` and
`children`.

Each property is in one of three states:

| State | Value |
|---|---|
| Set | Given by the user, a plan file or `toPlan` |
| Derived | Computed by a link (see [`link!`](@ref)), because it is not set |
| Missing | Neither; [`build`](@ref) leaves it out and the default of the constructor applies |

Setting a property to `missing` removes the set value; the property is then derived if it has a link. See
[`isderived`](@ref) and [`ismissing`](@ref Base.ismissing(::RecoPlan, ::Symbol)).

Properties are reached by name (`plan.name`), by path ([`getpath`](@ref), [`setpath!`](@ref)) and by keywords
([`setAll!`](@ref)). Each property has an `Observable` (`plan[:name]`) to which listeners are attached with `on`. Plans
are converted from algorithms and parameters with [`toPlan`](@ref) and saved with [`savePlan`](@ref).
"""
mutable struct RecoPlan{T} <: AbstractRecoPlan{T}
  parent::Union{Nothing, RecoPlan}
  const properties::Dict{Symbol, PlanProperty}
  # Listeners registered by path from this plan, see `on(f, plan, path)`
  const observers::Vector{Any}
  # Store of the `:shared` caches of built algorithms; subplans use the store of their root
  caches::CacheStore
  function RecoPlan{T}() where {T<:PlanTarget}
    properties = Dict{Symbol, PlanProperty}(name => PlanProperty() for name in visiblefields(T))
    return new{T}(nothing, properties, Any[], CacheStore())
  end
end

# A plan of `T` without values; plans are of the type without type parameters
emptyplan(::Type{T}) where {T<:PlanTarget} = RecoPlan{Base.typename(T).wrapper}()

"""
    RecoPlan(::Type{T}; kwargs...) where {T <: Union{AbstractImageReconstructionParameters,
                                                     AbstractImageReconstructionAlgorithm}}

Construct a plan of type `T` and set its own properties with the given keywords, with the rules of
[`setAll!`](@ref). Unlike `setAll!`, keywords do not reach properties of the same name deeper in the tree. All
properties start missing, so a `NamedTuple` is a value if the type of the property takes one, and an error otherwise.
"""
function RecoPlan(::Type{T}; kwargs...) where {T<:PlanTarget}
  plan = emptyplan(T)
  setkeywords!(plan, keywordpairs(kwargs), false)
  return plan
end

properties(plan::RecoPlan) = getfield(plan, :properties)

function planproperty(plan::RecoPlan{T}, name::Symbol) where {T}
  prop = get(properties(plan), name, nothing)
  isnothing(prop) || return prop
  names = rankednames(name, collect(propertynames(plan)))
  throw(PlanError(pathto(plan, name), "property `$name` does not exist in RecoPlan{$T}" * availabletext(names),
                  String.(names)))
end

availabletext(names) = isempty(names) ? "" : "; available: " * join(map(n -> "`$n`", names), ", ")

"""
    propertynames(plan::RecoPlan{T}) where {T}

Return a tuple of the properties of `plan`: the fields of `T` in their order, without fields starting with `_`.
"""
Base.propertynames(plan::RecoPlan{T}) where {T} = visiblefields(T)
"""
    getproperty(plan::RecoPlan{T}, name::Symbol) where {T}

Get the value of the property `name` of `plan`, set or derived, or `missing`. Equivalent to `plan.name`.

A vector of plans is returned as it is held. Changing it in place (`plan.steps[1] = x`, `push!`) is not supported: it
bypasses the plan like writing into an `Observable`. Set the vector as a whole, `plan.steps = [...]`.
"""
Base.getproperty(plan::RecoPlan{T}, name::Symbol) where {T} = planproperty(plan, name).value
"""
    getindex(plan::RecoPlan{T}, name::Symbol) where {T}

Return the `Observable` of the property `name` of `plan`. Equivalent to `plan[name]`. It holds the value of the
property, set or derived, and notifies its listeners of each change. A property keeps its `Observable` for the life of
the plan, also across [`clear!`](@ref).

Writing into the `Observable` directly (`plan[name][] = x`) is not supported: it skips the type check, the state of
the property and its links. Set properties through the plan, `plan.name = x`.
"""
Base.getindex(plan::RecoPlan{T}, name::Symbol) where {T} = planproperty(plan, name).observable

# Tree Interface
"""
    parent(plan::RecoPlan)

Return the parent of `plan`, or `nothing` for the root of a tree.
"""
AbstractTrees.parent(plan::RecoPlan) = getfield(plan, :parent)
AbstractTrees.ParentLinks(::Type{<:RecoPlan}) = AbstractTrees.StoredParents()
function AbstractTrees.children(plan::RecoPlan)
  result = Vector{RecoPlan}()
  for name in propertynames(plan)
    append!(result, plansin(properties(plan)[name].set))
  end
  return result
end

function root(plan::RecoPlan)
  p = plan
  while parent(p) !== nothing
    p = parent(p)
  end
  return p
end

# Plans held by a value: the value itself or the entries of a vector
plansin(x::RecoPlan) = RecoPlan[x]
plansin(x::AbstractVector) = containsplans(x) ? RecoPlan[v for v in x if v isa RecoPlan] : RecoPlan[]
plansin(x) = RecoPlan[]
containsplans(x::AbstractVector) = !isbitstype(eltype(x)) && any(v -> v isa RecoPlan, x)
containsplans(x) = false

# Call `f` on each plan of the tree below `plan`, `plan` first
function foreachplan(f, plan::RecoPlan)
  f(plan)
  for name in propertynames(plan)
    foreach(p -> foreachplan(f, p), plansin(properties(plan)[name].set))
  end
  return nothing
end

export types, type
types(::AbstractRecoPlan{T}) where {T<:PlanTarget} = Tuple(fieldtype(T, name) for name in visiblefields(T))
type(::AbstractRecoPlan{T}, name::Symbol) where {T<:PlanTarget} = fieldtype(T, name)

"""
    setproperty!(plan::RecoPlan{T}, name::Symbol, x)

Set the property `name` of `plan` to `x`. Equivalent to `plan.name = x`. The value is checked against the type of the
field of `T` and converted if needed; a plan fits a field if its type can. Parameters and algorithms, also as entries
of vectors, are converted to plans with [`toPlan`](@ref). Setting `missing` removes the set value, and the property is
derived if it has a link.

Setting a plan makes it part of the tree. A plan that is already part of a tree in another place, or given twice, is a
`PlanError`; set a `copy` instead. Vectors of plans are set as a whole; changing the vector of a property in place
bypasses the plan and is not supported. Derived properties whose sources change are computed again, and once the plan is consistent the
listeners of all changed properties are notified. Errors are [`PlanError`](@ref)s, also those of links that derive
from the property; on an error nothing changes.
"""
function Base.setproperty!(plan::RecoPlan{T}, name::Symbol, x) where {T}
  value = checkvalue(plan, name, planvalue(x))
  checkinsertion(plan, name, value)
  update!(plan) do changes
    assign!(changes, plan, name, value)
  end
  return planproperty(plan, name).value
end

# Parameters and algorithms are set as plans
planvalue(x::PlanTarget) = toPlan(x)
planvalue(x::AbstractVector) = !isbitstype(eltype(x)) && any(v -> v isa PlanTarget, x) ?
  map(v -> v isa PlanTarget ? toPlan(v) : v, x) : x
planvalue(x) = x

# Check a value for a property and convert it if needed
function checkvalue(plan::RecoPlan{T}, name::Symbol, x) where {T}
  planproperty(plan, name)
  t = type(plan, name)
  fits(t, x) && return x
  if !(x isa RecoPlan) && !containsplans(x)
    converted = try
      convert(t, x)
    catch err
      err isa MethodError || throw(PlanError(pathto(plan, name), err))
      nothing
    end
    !isnothing(converted) && converted isa t && return converted
  end
  description = x isa RecoPlan ? "a $(typeof(x))" : "a value of type $(typeof(x))"
  throw(PlanError(pathto(plan, name), "property `$name` of type $t cannot take $description"))
end
function acceptsvalue(plan::RecoPlan, name::Symbol, x)
  try
    checkvalue(plan, name, x)
    return true
  catch err
    err isa PlanError || rethrow()
    return false
  end
end

fits(t, ::Missing) = true
fits(t, ::RecoPlan{P}) where {P} = typeintersect(P, t) !== Union{}
function fits(t, value::AbstractVector)
  value isa t && return true
  containsplans(value) || return false
  bound = elementbound(t)
  isnothing(bound) && return false
  return all(x -> x isa RecoPlan ? fits(bound, x) : x isa bound, value)
end
fits(t, value) = value isa t

# Upper bound of the element type of the array types in `t`, or `nothing`
function elementbound(t)
  t === Any && return Any
  for u in Base.uniontypes(Base.unwrap_unionall(t))
    u isa DataType && u <: AbstractArray || continue
    s = u
    while s.name !== Base.typename(AbstractArray)
      s = supertype(s)
    end
    e = s.parameters[1]
    return e isa TypeVar ? e.ub : e
  end
  return nothing
end

# A plan given as a value must not be part of a tree in another place, be given twice or be an ancestor of `plan`
function checkinsertion(plan::RecoPlan, name::Symbol, value)
  plans = plansin(value)
  for (i, p) in enumerate(plans)
    if any(q -> q === p, view(plans, 1:i-1))
      throw(PlanError(pathto(plan, name), "the same plan is given twice; set a copy"))
    end
    q = plan
    while !isnothing(q)
      q === p && throw(PlanError(pathto(plan, name), "a plan cannot be set as a property of itself or of its subplans"))
      q = parent(q)
    end
    owner = parent(p)
    isnothing(owner) && continue
    held = parentstep(p)
    if owner !== plan || !(isempty(held) || first(held) === name)
      throw(PlanError(pathto(plan, name), "the plan is already part of a tree at `$(pathto(p))`; set a copy"))
    end
  end
  return nothing
end

# Changes of one update of a tree: properties whose value changed, linked properties to derive again, roots of
# subtrees that were removed, and how to undo the changes
mutable struct Changes
  const written::Vector{Tuple{RecoPlan, Symbol}}
  const recompute::Vector{Tuple{RecoPlan, Symbol}}
  const detached::Vector{RecoPlan}
  const undo::Vector{Any}
  structural::Bool
end
Changes() = Changes(Tuple{RecoPlan, Symbol}[], Tuple{RecoPlan, Symbol}[], RecoPlan[], Any[], false)

function markwritten!(changes::Changes, plan::RecoPlan, name::Symbol)
  any(w -> w[1] === plan && w[2] === name, changes.written) || push!(changes.written, (plan, name))
  return changes
end

function remember!(changes::Changes, prop::PlanProperty)
  set, value, link = prop.set, prop.value, prop.link
  push!(changes.undo, () -> (prop.set = set; prop.value = value; prop.link = link))
  return changes
end

function setparent!(changes::Changes, plan::RecoPlan, p)
  old = parent(plan)
  push!(changes.undo, () -> setfield!(plan, :parent, old))
  setfield!(plan, :parent, p)
  return changes
end

# Apply the changes of `f(changes)` to the tree of `plan`: derive linked properties again and let listeners by path
# follow replaced subtrees. If an error occurs, the changes are undone and the error is thrown. Otherwise the listeners
# of all changed properties are notified, once the tree is consistent.
function update!(f, plan::RecoPlan)
  changes = Changes()
  try
    f(changes)
    errors = PlanError[]
    propagate!(root(plan), changes, errors)
    for detached in changes.detached
      append!(changes.recompute, linkedproperties(detached))
      propagate!(detached, changes, errors)
    end
    isempty(errors) || throw(first(errors))
  catch
    foreach(undo -> undo(), Iterators.reverse(changes.undo))
    rethrow()
  end
  observables = map(w -> properties(w[1])[w[2]], changes.written)
  callbacks = changes.structural ? retarget!(root(plan), observables) : Any[]
  foreach(prop -> Observables.setexcludinghandlers!(prop.observable, prop.value), observables)
  foreach(prop -> notify(prop.observable), observables)
  foreach(callback -> callback(), callbacks)
  return plan
end

# Set the value of a property without checks; part of an update
function assign!(changes::Changes, plan::RecoPlan, name::Symbol, value)
  prop = properties(plan)[name]
  remember!(changes, prop)
  oldplans = plansin(prop.set)
  newplans = plansin(value)
  for p in oldplans
    if !any(q -> q === p, newplans)
      setparent!(changes, p, nothing)
      push!(changes.detached, p)
    end
  end
  for p in newplans
    setparent!(changes, p, plan)
    append!(changes.recompute, linkedproperties(p))
  end
  changes.structural |= !isempty(oldplans) || !isempty(newplans)
  prop.set = value
  if ismissing(value) && !isnothing(prop.link)
    push!(changes.recompute, (plan, name))
  else
    prop.value = value
    markwritten!(changes, plan, name)
  end
  return changes
end

"""
    isderived(plan::RecoPlan, name::Symbol)

Return `true` if the property `name` of `plan` is derived: it has a link (see [`link!`](@ref)) and no set value. Its
value is `missing` if a source of the link is missing or does not exist.
"""
function isderived(plan::RecoPlan, name::Symbol)
  prop = planproperty(plan, name)
  return ismissing(prop.set) && !isnothing(prop.link)
end
export isderived

"""
    ismissing(plan::RecoPlan, name::Symbol)

Return `true` if the property `name` of `plan` has no value, neither set nor derived. [`build`](@ref) leaves such a
property out, so that the default of the constructor applies.
"""
Base.ismissing(plan::RecoPlan, name::Symbol) = ismissing(planproperty(plan, name).value)

export clear!
"""
    clear!(plan::RecoPlan, preserve::Bool = true)

Set all properties of `plan` to `missing`. If `preserve` is `true`, nested plans are kept and cleared, otherwise they are
removed as well. The `Observable`s of the properties, their listeners and their links stay. Listeners of changed
properties are notified, and derived properties are computed again.
"""
function clear!(plan::RecoPlan, preserve::Bool = true)
  update!(plan) do changes
    clear!(changes, plan, preserve)
  end
  return plan
end
function clear!(changes::Changes, plan::RecoPlan, preserve::Bool)
  for name in propertynames(plan)
    prop = properties(plan)[name]
    if preserve && !isempty(plansin(prop.set))
      foreach(p -> clear!(changes, p, preserve), plansin(prop.set))
    elseif !ismissing(prop.set)
      assign!(changes, plan, name, missing)
    end
  end
  return changes
end

"""
    copy(plan::RecoPlan)

Copy the tree of `plan` with its values and links. The copy shares the cache store of the plan, and so its cached
results (see [`@cached`](@ref)). Values that are not plans are shared. The copy has no listeners. Links whose sources are
outside of the copied tree have no source in the copy, until the copy becomes part of a tree that has them.
"""
function Base.copy(plan::RecoPlan)
  result = copytree(plan)
  setfield!(result, :caches, cachestore(plan))
  update!(result) do changes
    append!(changes.recompute, linkedproperties(result))
  end
  return result
end

function copytree(plan::RecoPlan{T}) where {T}
  result = RecoPlan{T}()
  for name in propertynames(plan)
    prop = properties(plan)[name]
    target = properties(result)[name]
    set = prop.set
    if set isa RecoPlan
      set = copytree(set)
    elseif containsplans(set)
      set = map(x -> x isa RecoPlan ? copytree(x) : x, set)
    end
    foreach(p -> setfield!(p, :parent, result), plansin(set))
    target.set = set
    target.link = prop.link
    target.value = ismissing(set) ? prop.value : set
    Observables.setexcludinghandlers!(target.observable, target.value)
  end
  return result
end

export parent!, parentproperty, parentproperties
"""
    parent!(plan::RecoPlan, parent::RecoPlan)

Set the parent of `plan` to `parent`. Setting a plan as a property of another sets its parent; this function is for
custom deserialization.
"""
parent!(plan::RecoPlan, parent::RecoPlan) = setfield!(plan, :parent, parent)
"""
    parentproperties(plan::RecoPlan)

Return the path of `plan` from the root of its tree as a vector of property names and indices of vector entries, such
as `[:solver, :steps, 2]`. Return an empty vector if `plan` has no parent. See [`pathto`](@ref) for the path as a
string.
"""
parentproperties(plan::RecoPlan) = pathsteps(plan)
"""
    parentproperty(plan::RecoPlan)

Return the name of the property of the parent of `plan` that holds `plan`, directly or as an entry of a vector. Return
`nothing` if `plan` has no parent.
"""
function parentproperty(plan::RecoPlan)
  steps = parentstep(plan)
  return isempty(steps) ? nothing : first(steps)
end

# Steps from the parent of `plan` to `plan`: a property name and, for an entry of a vector, its index
function parentstep(plan::RecoPlan)
  p = parent(plan)
  isnothing(p) && return PathStep[]
  for name in propertynames(p)
    value = properties(p)[name].set
    value === plan && return PathStep[name]
    if value isa AbstractVector && !isbitstype(eltype(value))
      i = findfirst(x -> x === plan, value)
      isnothing(i) || return PathStep[name, i]
    end
  end
  return PathStep[]
end

# Steps from the root to `plan`
function pathsteps(plan::RecoPlan)
  steps = PathStep[]
  p = plan
  while !isnothing(parent(p))
    prepend!(steps, parentstep(p))
    p = parent(p)
  end
  return steps
end

export build
"""
    build(plan::RecoPlan{T}) where {T}

Recursively build a plan from a `RecoPlan` by converting all properties to their actual values using keyword argument
constructors. Missing properties are left out, so that the constructor uses its defaults.

All errors of the plan are collected and thrown as [`PlanErrors`](@ref): required properties without value, failed
checks of `@validate` blocks and other errors of constructors, each with its path. A plan with an error in one of its
subplans is not constructed, and after the first error no algorithm is, because its state can be expensive to compute.

The values are constructed in [`withcaches`](@ref) with the cache store of the root plan: all algorithms built from the
plan and from its copies share their `:shared` caches, see [`@cached`](@ref).
"""
function build(plan::RecoPlan{T}) where {T<:PlanTarget}
  errors = PlanError[]
  value = withcaches(() -> construct(plan, errors), cachestore(plan))
  isempty(errors) || throw(PlanErrors(errors))
  return value
end
build(plans::AbstractArray{<:RecoPlan}) = map(build, plans)

# Construct the value of a plan and its nested plans, or add to `errors` and return `nothing`
function construct(plan::RecoPlan{T}, errors::Vector{PlanError}) where {T<:PlanTarget}
  fields = Dict{Symbol, Any}()
  complete = true
  for name in propertynames(plan)
    value = properties(plan)[name].value
    # Recursively construct nested plans
    if value isa RecoPlan
      value = construct(value, errors)
      complete &= !isnothing(value)
    elseif containsplans(value)
      failed = Ref(false)
      value = map(value) do x
        x isa RecoPlan || return x
        x = construct(x, errors)
        failed[] |= isnothing(x)
        return x
      end
      complete &= !failed[]
    end
    # Remove missing values
    ismissing(value) || (fields[name] = value)
  end
  for name in requiredmissing(plan)
    push!(errors, PlanError(pathto(plan, name), "the required property has no value"))
    complete = false
  end
  complete || return nothing
  T <: AbstractImageReconstructionAlgorithm && !isempty(errors) && return nothing
  try
    return with(() -> T(; fields...), BUILDING => T)
  catch err
    err isa InterruptException && rethrow()
    append!(errors, builderrors(plan, err))
    # Thrown here, the errors of the root plan keep the stack trace of the exception
    isnothing(parent(plan)) && throw(PlanErrors(errors))
    return nothing
  end
end

# The errors for an exception of the constructor of a plan
function builderrors(plan::RecoPlan{T}, err) where {T}
  if err isa ValidationError && T <: err.type
    return map(err.failures) do (fields, cause)
      paths = String[pathto(plan, name) for name in fields]
      return length(paths) == 1 ? PlanError(only(paths), cause) : PlanError(pathto(plan), cause, paths)
    end
  elseif err isa PlanError && Symbol(first(split(err.path, r"[.\[]"))) in propertynames(plan)
    # Thrown by `validate!` with the name of a field
    prefix = isnothing(parent(plan)) ? "" : pathto(plan) * "."
    return [PlanError(prefix * err.path, err.cause, err.names)]
  end
  return [PlanError(pathto(plan), err)]
end

# The store of a plan is the store of its root plan
cachestore(plan::RecoPlan) = getfield(root(plan), :caches)

"""
    cachesize!(plan::RecoPlan, name::Symbol, n::Integer)
    empty!(plan::RecoPlan, name::Symbol)
    emptycaches!(plan::RecoPlan)
    cacheinfo(plan::RecoPlan)
    cacheinfo(plan::RecoPlan, name::Symbol)

[`cachesize!`](@ref), [`empty!`](@ref Base.empty!(::Union{CacheStore, AbstractImageReconstructionAlgorithm}, ::Symbol)),
[`emptycaches!`](@ref) and [`cacheinfo`](@ref) on the cache store of the root plan of `plan`, which [`build`](@ref)
uses for `:shared` caches.
"""
cachesize!(plan::RecoPlan, name::Symbol, n::Integer) = cachesize!(cachestore(plan), name, n)
Base.empty!(plan::RecoPlan, name::Symbol) = (empty!(cachestore(plan), name); plan)
emptycaches!(plan::RecoPlan) = (emptycaches!(cachestore(plan)); plan)
cacheinfo(plan::RecoPlan) = cacheinfo(cachestore(plan))
cacheinfo(plan::RecoPlan, name::Symbol) = cacheinfo(cachestore(plan), name)

# Properties without value and without a default, if the defaults of the type are known
function requiredmissing(plan::RecoPlan{T}) where {T}
  defaults = fielddefaults(T)
  isnothing(defaults) && return Symbol[]
  return Symbol[name for name in propertynames(plan) if ismissing(plan, name) && !haskey(defaults, name)]
end

export toPlan
"""
    toPlan(value::Union{AbstractImageReconstructionParameters, AbstractImageReconstructionAlgorithm})

Convert parameters or an algorithm to a (nested) `RecoPlan` of their visible fields. Nested parameters and algorithms
become plans, also entries of vectors. All properties are set.
"""
function toPlan(value::PlanTarget)
  plan = emptyplan(typeof(value))
  update!(plan) do changes
    for name in visiblefields(typeof(value))
      assign!(changes, plan, name, checkvalue(plan, name, planvalue(getfield(value, name))))
    end
  end
  return plan
end

include("Paths.jl")
include("Links.jl")
include("Keywords.jl")
include("Serialization.jl")
include("Registries.jl")
include("Show.jl")
include("Sweeps.jl")
