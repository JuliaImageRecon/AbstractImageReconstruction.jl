export getpath, setpath!, pathto, fielddoc

# Steps of a path: property names and indices of vector entries
function parsepath(path::AbstractString)
  steps = Any[]
  isempty(path) && return steps
  for part in split(path, '.')
    m = match(r"^([^\[\]\s]+)((?:\[\d+\])*)$", part)
    isnothing(m) && throw(PlanError(String(path), "invalid path `$path`: parts are names with optional indices, " *
                                                  "as in `steps[2].iterations`"))
    push!(steps, Symbol(m.captures[1]))
    for index in eachmatch(r"\[(\d+)\]", m.captures[2])
      push!(steps, parse(Int, index.captures[1]))
    end
  end
  return steps
end
function parsepath(path::AbstractVector)
  steps = Any[]
  for step in path
    if step isa Symbol || step isa Integer
      push!(steps, step isa Integer ? Int(step) : step)
    elseif step isa AbstractString
      push!(steps, Symbol(step))
    else
      throw(PlanError(pathstring(steps), "invalid part `$step` of a path: parts are symbols and integers"))
    end
  end
  return steps
end
parsepath(path::Symbol) = Any[path]

function pathstring(steps)
  io = IOBuffer()
  for step in steps
    if step isa Integer
      print(io, "[", step, "]")
    else
      position(io) > 0 && print(io, ".")
      print(io, step)
    end
  end
  return String(take!(io))
end

"""
    pathto(plan::RecoPlan)
    pathto(plan::RecoPlan, name::Symbol)

Return the path of `plan`, or of its property `name`, from the root of its tree as a string, such as
`"solver.steps[2]"`. The path of the root is `""`. See [`getpath`](@ref).
"""
pathto(plan::RecoPlan) = pathstring(pathsteps(plan))
pathto(plan::RecoPlan, name::Symbol) = pathstring(push!(pathsteps(plan), name))

# Follow the steps of a path from `plan`. Return the plan and name of the last property on the path and the value at the
# end of the path, an entry of that property if the path ends with indices. With `strict = false`, return `nothing`
# instead of throwing for a path that does not exist.
function walkpath(plan::RecoPlan, steps::Vector{Any}; strict::Bool = true)
  fail(n, message, names = String[]) =
    strict ? throw(PlanError(pathstring(vcat(pathsteps(plan), steps[1:n])), message, names)) : nothing
  isempty(steps) && return fail(0, "empty path")
  current = plan
  holder = nothing
  name = nothing
  for (i, step) in enumerate(steps)
    where = i == 1 ? (isnothing(parent(plan)) ? "the plan" : "`$(pathto(plan))`") : "`$(pathstring(steps[1:i-1]))`"
    if step isa Symbol
      if !(current isa RecoPlan)
        what = ismissing(current) ? "is missing" : "holds a value of type $(typeof(current)), not a plan"
        return fail(i, "`$step` does not exist: $where $what")
      end
      prop = get(properties(current), step, nothing)
      if isnothing(prop)
        names = rankednames(step, collect(propertynames(current)))
        return fail(i, "`$step` does not exist in $where, a $(typeof(current))" * availabletext(names), String.(names))
      end
      holder, name = current, step
      current = prop.value
    else
      if !(current isa AbstractVector)
        return fail(i, "index $step does not exist: $where is not a vector")
      end
      if !checkbounds(Bool, current, step)
        return fail(i, "index $step does not exist in $where with indices $(eachindex(current))",
                    string.(collect(eachindex(current))))
      end
      current = current[step]
    end
  end
  return holder, name, current
end

"""
    getpath(plan::RecoPlan, path)

Return the value at `path` from `plan`: a property of `plan` or of a plan below it, or an entry of a vector. A path is
a string such as `"model.gridding.fov"` or `"steps[2].iterations"`, or a vector of symbols and integers such as
`[:steps, 2, :iterations]`. Algorithms have no extra level. An invalid path is a [`PlanError`](@ref) that names the
first part that does not exist and the names available there.
"""
getpath(plan::RecoPlan, path) = last(walkpath(plan, parsepath(path)))

"""
    setpath!(plan::RecoPlan, path, value)

Set the property at `path` from `plan` to `value`, as `setproperty!` does. The path ends with a property name, see
[`getpath`](@ref).
"""
function setpath!(plan::RecoPlan, path, value)
  holder, name = lastproperty(plan, parsepath(path))
  setproperty!(holder, name, value)
  return value
end

function lastproperty(plan::RecoPlan, steps::Vector{Any})
  holder, name, _ = walkpath(plan, steps)
  if !(last(steps) isa Symbol)
    throw(PlanError(pathstring(vcat(pathsteps(plan), steps)), "the path ends with an index, not a property name"))
  end
  return holder, name
end

"""
    fielddoc(plan::RecoPlan, path)

Return the docstring of the field at `path` from `plan` (see [`getpath`](@ref)) as a string, or `nothing` if the field
has none. `@parameter`, `@chain` and `@reconstruction` keep docstrings of fields.
"""
function fielddoc(plan::RecoPlan, path)
  holder, name = lastproperty(plan, parsepath(path))
  return fielddoc(typeof(holder).parameters[1], name)
end
# Docstrings of the fields of `T` recorded by the macros, or `nothing`
fielddocs(::Type) = nothing

function fielddoc(T::Type, name::Symbol)
  docs = fielddocs(T)
  !isnothing(docs) && haskey(docs, name) && return string(docs[name])
  binding = Base.Docs.Binding(parentmodule(T), nameof(T))
  meta = Base.Docs.meta(parentmodule(T))
  haskey(meta, binding) || return nothing
  for docstr in values(meta[binding].docs)
    fields = get(docstr.data, :fields, nothing)
    if fields isa AbstractDict && haskey(fields, name)
      return string(fields[name])
    end
  end
  return nothing
end

"""
    fielddefaults(::Type{T})

Return the defaults of the fields of `T` as a `NamedTuple` of the expressions, as strings, or `nothing` if they are
unknown. A field missing in the tuple has no default. `@parameter`, `@chain` and `@reconstruction` define this method;
printing a plan shows the defaults of its missing properties and marks required ones.
"""
fielddefaults(::Type) = nothing

# Names of `names` similar to `name`, closest first
function similarnames(name::Symbol, names)
  s = lowercase(string(name))
  scored = Tuple{Int, Symbol}[]
  for n in unique(names)
    t = lowercase(string(n))
    d = editdistance(s, t)
    if d <= max(1, div(length(s), 3)) || (min(length(s), length(t)) >= 3 && (startswith(t, s) || startswith(s, t)))
      push!(scored, (d, n))
    end
  end
  return Symbol[n for (_, n) in sort!(scored; by = first)]
end
# All names, similar ones first
function rankednames(name::Symbol, names)
  similar = similarnames(name, names)
  return vcat(similar, Symbol[n for n in unique(names) if !(n in similar)])
end

function editdistance(a::AbstractString, b::AbstractString)
  a, b = collect(a), collect(b)
  previous = collect(0:length(b))
  current = similar(previous)
  for i in 1:length(a)
    current[1] = i
    for j in 1:length(b)
      cost = a[i] == b[j] ? 0 : 1
      current[j + 1] = min(previous[j + 1] + 1, current[j] + 1, previous[j] + cost)
    end
    previous, current = current, previous
  end
  return previous[end]
end

# A listener registered by path; it follows the property at the path when a subtree on the path is replaced
mutable struct PlanObserver
  const f::Any
  const origin::RecoPlan
  const steps::Vector{Any}
  const kwargs::Any
  observable::Union{Nothing, Observable}
  handle::Any
end
Base.show(io::IO, observer::PlanObserver) = print(io, "PlanObserver(\"", pathstring(observer.steps), "\")")

function attach!(observer::PlanObserver, observable)
  if !isnothing(observer.observable)
    off(observer.handle)
  end
  observer.observable = observable
  observer.handle = isnothing(observable) ? nothing : on(observer.f, observable; observer.kwargs...)
  return observer
end

# Let the listeners by path of the tree of `root` follow replaced subtrees; return calls of the listeners that moved,
# except those whose property is among the `written` ones, which notify them anyway
function retarget!(root::RecoPlan, written)
  callbacks = Any[]
  foreachplan(root) do plan
    for observer in getfield(plan, :observers)
      found = walkpath(plan, observer.steps; strict = false)
      observable = isnothing(found) ? nothing : properties(found[1])[found[2]].observable
      if observable !== observer.observable
        attach!(observer, observable)
        any(prop -> prop.observable === observable, written) && continue
        value = isnothing(found) ? missing : found[3]
        push!(callbacks, () -> observer.f(value))
      end
    end
  end
  return callbacks
end

"""
    on(f, plan::RecoPlan, name::Symbol; kwargs...)

Add `f` as a listener to the `Observable` of the property `name` of `plan`, see
[`getindex`](@ref Base.getindex(::RecoPlan, ::Symbol)). `f` is called with the value whenever the property changes,
set or derived. The listener stays with the `Observable`: if the plan is replaced as a subtree of another plan, `f`
observes the replaced plan. Keywords are passed to `Observables.on`.
"""
Observables.on(f, plan::RecoPlan, name::Symbol; kwargs...) = on(f, plan[name]; kwargs...)

"""
    on(f, plan::RecoPlan, path; kwargs...)

Add `f` as a listener to the property at `path` from `plan`, see [`getpath`](@ref). Unlike a listener of an
`Observable`, it follows the path: when a subtree on the path is replaced, `f` observes the property of the new subtree
and is called with its value. Return an object that `off(observer)` takes to remove the listener.
"""
function Observables.on(f, plan::RecoPlan, path::Union{AbstractString, AbstractVector}; kwargs...)
  steps = parsepath(path)
  holder, name = lastproperty(plan, steps)
  observer = PlanObserver(f, plan, steps, (; (k => v for (k, v) in pairs(kwargs) if k !== :update)...), nothing,
                          nothing)
  observer.observable = properties(holder)[name].observable
  observer.handle = on(f, observer.observable; kwargs...)
  push!(getfield(plan, :observers), observer)
  return observer
end

"""
    off(plan::RecoPlan, name::Symbol, f)
    off(observer)

Remove `f` from the listeners of the property `name` of `plan`, or remove a listener registered by path.
"""
Observables.off(plan::RecoPlan, name::Symbol, f) = off(plan[name], f)
function Observables.off(observer::PlanObserver)
  attach!(observer, nothing)
  filter!(o -> o !== observer, getfield(observer.origin, :observers))
  return nothing
end
