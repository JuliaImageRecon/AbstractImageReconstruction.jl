export AbstractRecoPlan, RecoPlan
# Types that a plan describes: parameters and algorithms are nodes of a plan tree
const PlanTarget = Union{AbstractImageReconstructionParameters, AbstractImageReconstructionAlgorithm}
abstract type AbstractRecoPlan{T<:PlanTarget} end
"""
    RecoPlan{T <: Union{AbstractImageReconstructionParameters, AbstractImageReconstructionAlgorithm}}

Configuration template for an image reconstruction algorithm or parameters of type `T`. 
A `RecoPlan{T}` has the same properties with type checking as `T` with the exception that properties can be missing and nested algorithms and parameters can again be `RecoPlan`s.

Plans can be nested and form a tree. A parent plan can be accessed with `parent` and set with `parent!`. Algorithms and parameters can be converted to a plan with `toPlan`.

Plans feature serialization with `savePlan` and `loadPlan` and the ability to attach callbacks to property changes with `Observables` and `on`.
"""
mutable struct RecoPlan{T} <: AbstractRecoPlan{T}
  parent::Union{Nothing, AbstractRecoPlan}
  values::Dict{Symbol, Observable{Any}}
  """
      RecoPlan(::Type{T}; kwargs...) where {T <: Union{AbstractImageReconstructionParameters,
                                                       AbstractImageReconstructionAlgorithm}}

  Construct a RecoPlan of type `T` and set the properties with the given keyword arguments.
  """
  function RecoPlan(::Type{T}; kwargs...) where {T<:PlanTarget}
    dict = Dict{Symbol, Observable{Any}}()
    for field in visiblefields(T)
      dict[field] = Observable{Any}(missing)
    end
    plan = new{getfield(parentmodule(T), nameof(T))}(nothing, dict)
    setAll!(plan; kwargs...)
    return plan
  end
end

"""
    propertynames(plan::RecoPlan{T}) where {T}

Return a tupel of configurable properties of `T`. Unlike `propertynames(T)` this does not include properties starting with `_`.
"""
Base.propertynames(plan::RecoPlan{T}) where {T} = Tuple(keys(getfield(plan, :values)))
"""
    getproperty(plan::RecoPlan{T}, name::Symbol) where {T}

Get the property `name` of `plan`. Equivalent to `plan.name`.
"""
Base.getproperty(plan::RecoPlan{T}, name::Symbol) where {T} = getfield(plan, :values)[name][]
"""
    getindex(plan::RecoPlan{T}, name::Symbol) where {T}

Return the `Observable` for the `name` property of `plan`. Equivalent to `plan[name]`.
"""
Base.getindex(plan::RecoPlan{T}, name::Symbol) where {T} = getfield(plan, :values)[name]

# Tree Interface
"""
    parent(plan::RecoPlan)

Return the parent of `plan`.
"""
AbstractTrees.parent(plan::RecoPlan) = getfield(plan, :parent)
AbstractTrees.ParentLinks(::Type{<:RecoPlan}) = AbstractTrees.StoredParents()
function AbstractTrees.children(plan::RecoPlan)
  result = Vector{RecoPlan}()
  for prop in propertynames(plan)
    if getproperty(plan, prop) isa RecoPlan
      push!(result, getproperty(plan, prop))
    end
  end
  return result
end

export types, type
types(::AbstractRecoPlan{T}) where {T<:PlanTarget} = Tuple(fieldtype(T, name) for name in visiblefields(T))
type(::AbstractRecoPlan{T}, name::Symbol) where {T<:PlanTarget} = fieldtype(T, name)

"""
    setproperty!(plan::RecoPlan{T}, name::Symbol, x::X) where {T, X}
  
Set the property `name` of `plan` to `x`. Equivalent to `plan.name = x`. Triggers callbacks attached to the property.
"""
function Base.setproperty!(plan::RecoPlan{T}, name::Symbol, x::X) where {T, X}  
  if !haskey(getfield(plan, :values), name)
    error("type $T has no field $name")
  end

  t = type(plan, name)
  if validvalue(plan, t, x) 
    getfield(plan, :values)[name][] = x
  else
    getfield(plan, :values)[name][] = convert(t, x)
  end

  if x isa AbstractRecoPlan
    parent!(x, plan)
  end

  return Base.getproperty(plan, name)
end
validvalue(plan, t, value::Missing) = true
validvalue(plan, t::Type{T}, value::Missing) where T = true
validvalue(plan, ::Type{T}, value::X) where {T, X <: T} = true
validvalue(plan, ::Type{T}, value::AbstractRecoPlan{<:T}) where T = true
# RecoPlans are stripped of parameters
validvalue(plan, t::UnionAll, ::AbstractRecoPlan{T}) where T = T <: t || T <: Base.typename(t).wrapper
validvalue(plan, t::Type{Union}, value) = validvalue(plan, t.a, value) || validvalue(plan, t.b, value)
validvalue(plan, t, value) = false
validvalue(plan, ::Type{arrT}, value::AbstractArray) where {T, arrT <: AbstractArray{T}} = all(x -> validvalue(plan, T, x), value)

#X <: t || X <: RecoPlan{<:t} || ismissing(x)

export setAll!
"""
    setAll!(plan::RecoPlan, name::Symbol, x)

Recursively set the property `name` of each nested `RecoPlan` of `plan` to `x`.
"""
function setAll!(plan::AbstractRecoPlan, name::Symbol, x)
  set = Ref(false)
  found = Ref(false)
  setAll!(plan, name, x, set, found)
  if !set[]
    if !found[]
      @warn "Could not set all `$name` properties of plan: Property not found"
    else
      @warn "Could not set all `$name` properties of plan: Property of type $(typeof(x)) cannot be converted to the correct type"
    end
  end
  return nothing
end

function setAll!(plan::RecoPlan{T}, name::Symbol, x, set, found) where {T<:PlanTarget}
  fields = getfield(plan, :values)
  
  # Filter out nested plans
  nestedPlans = filter(entry -> begin 
    val = Observables.to_value(last(entry))
    return isa(val, AbstractRecoPlan) || isa(val, AbstractArray{<:AbstractRecoPlan})
  end, fields)

  # Recursively call setAll! on nested plans
  for (key, nested) in nestedPlans
    key != name && setAll!(Observables.to_value(nested), name, x, set, found)
  end

  # Set the value of the field
  if hasproperty(plan, name)
    try
      found[] |= true
      Base.setproperty!(plan, name, x)
      set[] |= true
    catch ex
      @warn "Could not set $name of $T with value of type $(typeof(x))"
    end
  end
  return nothing
end
setAll!(plans::AbstractArray{<:AbstractRecoPlan}, name::Symbol, args...) = foreach(p -> setAll!(p, name, args...), plans) 
"""
    setAll!(plan::AbstractRecoPlan; kwargs...)

Call `setAll!` with each given keyword argument.
"""
function setAll!(plan::AbstractRecoPlan; kwargs...)
  for key in keys(kwargs)
    setAll!(plan, key, kwargs[key])
  end
end
"""
    setAll!(plan::AbstractRecoPlan, dict::Union{Dict{Symbol, Any}, Dict{String, Any}})

Call `setAll!` with each entries of the dict.
"""
setAll!(plan::AbstractRecoPlan, dict::Dict{Symbol, Any}) = setAll!(plan; dict...)
setAll!(plan::AbstractRecoPlan, dict::Dict{String, Any}) = setAll!(plan, Dict{Symbol, Any}(Symbol(k) => v for (k,v) in dict))

export clear!
"""
    clear!(plan::RecoPlan, preserve::Bool = true)

Clear all properties of `plan`. If `preserve` is `true`, nested `RecoPlan`s are preserved.
"""
function clear!(plan::RecoPlan{T}, preserve::Bool = true) where {T<:PlanTarget}
  dict = getfield(plan, :values)
  for key in keys(dict)
    value = dict[key][]
    if typeof(value) <: RecoPlan && preserve 
      clear!(value, preserve)
    else
      value = missing
    end
    dict[key] = Observable{Any}(value)
  end
  return plan
end

function Base.copy(plan::RecoPlan{T}) where {T}
  # Old storage
  old_vals = getfield(plan, :values)

  # New observables and empty values
  new_plan = RecoPlan(T)
  
  for (name, obs) in old_vals
    v = obs[]
    new_v = if v isa RecoPlan
      copy(v) # recursively clone RecoPlan subtree
    elseif v isa AbstractArray{<:AbstractRecoPlan}
      map(copy, v)
    else
      v # share proper values
    end
    # Reuse type-checking and parent construction
    Base.setproperty!(new_plan, name, new_v)
  end

  return new_plan
end


export parent!, parentproperty, parentproperties
"""
    parent!(plan::RecoPlan, parent::RecoPlan)

Set the parent of `plan` to `parent`.
"""
parent!(plan::RecoPlan, parent::AbstractRecoPlan) = setfield!(plan, :parent, parent)
"""
    parentproperties(plan::RecoPlan)

Return a vector of property names of `plan` in its parent, s.t. `getproperty(parent(plan), last(parentproperties(plan))) === plan`. Return an empty vector if `plan` has no parent.
"""
function parentproperties(plan::AbstractRecoPlan)
  trace = Symbol[]
  return parentproperties!(trace, plan)
end
"""
    parentproperty(plan::RecoPlan)

Return the property name of `plan` in its parent, s.t. `getproperty(parent(plan), parentproperty(plan)) === plan`. Return `nothing` if `plan` has no parent.
"""
function parentproperty(plan::AbstractRecoPlan)
  p = parent(plan)
  if !isnothing(p)
    for property in propertynames(p)
      if getproperty(p, property) === plan
        return property
      end
    end
  end
  return nothing
end
function parentproperties!(trace::Vector{Symbol}, plan::AbstractRecoPlan)
  p = parent(plan)
  parentprop = parentproperty(plan)
  if !isnothing(p) && !isnothing(parentprop)
    pushfirst!(trace, parentprop)
    return parentproperties!(trace, p)
  end
  return trace
end

"""
    ismissing(plan::RecoPlan, name::Symbol)
Indicate if the property `name` of `plan` is missing.
"""
Base.ismissing(plan::RecoPlan, name::Symbol) = ismissing(getfield(plan, :values)[name])

export build
"""
    build(plan::RecoPlan{T}) where {T}

Recursively build a plan from a `RecoPlan` by converting all properties to their actual values using keyword argument
constructors. Missing properties are left out, so that the constructor uses its defaults.

An algorithm is then prepared with [`prepare`](@ref AbstractImageReconstruction.prepare) in a turn of the algorithm.
"""
function build(plan::RecoPlan{T}) where {T<:PlanTarget}
  fields = Dict{Symbol, Any}()
  for (name, value) in getfield(plan, :values)
    value = Observables.to_value(value)
    # Recursively build nested plans
    if value isa RecoPlan || value isa AbstractArray{<:RecoPlan}
      value = build(value)
    end
    # Remove missing values
    ismissing(value) || (fields[name] = value)
  end
  return finish(T(; fields...))
end
build(plans::AbstractArray{<:RecoPlan}) = map(build, plans)

finish(param::AbstractImageReconstructionParameters) = param
function finish(algo::AbstractImageReconstructionAlgorithm)
  lock(() -> prepare(algo), algo)
  return algo
end

export toPlan
"""
    toPlan(value::Union{AbstractImageReconstructionParameters, AbstractImageReconstructionAlgorithm})

Convert parameters or an algorithm to a (nested) `RecoPlan` of their visible fields.
"""
function toPlan(value::PlanTarget)
  plan = RecoPlan(typeof(value))
  for field in visiblefields(typeof(value))
    x = getfield(value, field)
    if x isa PlanTarget
      x = toPlan(plan, x)
    end
    Base.setproperty!(plan, field, x)
  end
  return plan
end
function toPlan(parent::AbstractRecoPlan, x)
  plan = toPlan(x)
  parent!(plan, parent)
  return plan
end

include("Serialization.jl")
include("Show.jl")
include("Listeners.jl")
include("Sweeps.jl")