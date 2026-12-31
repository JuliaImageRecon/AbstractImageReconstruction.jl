# Plans of the registry of a modality: loading by name, reconstructing, options and checks

export options, testplans

"""
    RecoPlan(m::AbstractModality, name::AbstractString; kwargs...)

Load the plan `name` of the registry of `m` (a file name without `.toml` in one of its folders, see
[`PlanRegistry`](@ref)) or the plan file at the path `name`, with [`loadPlan`](@ref), and set the keywords with
[`setAll!`](@ref). `m` may also be a caller's [`AbstractPlanStyle`](@ref).
"""
function RecoPlan(style::AbstractPlanStyle, name::AbstractString; kwargs...)
  plan = loadPlan(planfile(style, name), style)
  isempty(kwargs) || setAll!(plan; kwargs...)
  return plan
end

"""
    reconstruct(m::AbstractModality, name::AbstractString, inputs...; cache = true, kwargs...)

Load the plan `name` as [`RecoPlan(m, name)`](@ref RecoPlan(::AbstractPlanStyle, ::AbstractString)) does, set the
keywords with [`setAll!`](@ref), build it and reconstruct the `inputs` with the algorithm.

If the file has a [`RecoForm`](@ref), a keyword is a key of the form or, if the form does not have it, a property of the
plan. Keywords are skipped with a warning if neither has them, or if a setting does not exist with the current choices,
so that one set of keywords can serve several forms. If a choice of the form is replaced by parameters that are none of the
choices, their properties are set by keywords as well.

The registry of `m` keeps the plan as loaded, with its plan store, by its file and the modification time of the file.
Each call works on a `copy` of the kept plan, which shares the plan store: results of `:shared` caches (see
[`@cached`](@ref)) are reused by later calls, and the keywords of one call do not carry over to the next. A changed file
is loaded again. The results stay in memory, also that of a GPU, until the plan is dropped: the registry keeps the 3
most recently used plans, or the number set with [`cachesize!(m, n)`](@ref cachesize!(::AbstractPlanStyle, ::Integer)),
and [`emptycaches!(m)`](@ref emptycaches!(::AbstractPlanStyle)) drops all. With `cache = false`, the call neither uses nor
keeps a plan. A property of the plan with the name `cache` cannot be set by this keyword: set it on a plan loaded with
`RecoPlan`.
"""
function reconstruct(style::AbstractPlanStyle, name::AbstractString, inputs...; cache::Union{Nothing, Bool} = nothing, kwargs...)
  file = planfile(style, name)
  plan = something(cache, true) ? copy(keptplan(style, file)) : loadfile(file, style)
  setkeywords!(plan, keywordpairs(kwargs))
  # In a form, the property has another key
  if !isnothing(cache) && plan isa RecoPlan && :cache in allnames(RecoPlan[plan], true)
    throw(ArgumentError("the plan `$name` has a property `cache`, but the keyword `cache` of `reconstruct` keeps results " *
                        "for later calls; load the plan with `RecoPlan`, set its property and reconstruct with " *
                        "`build(plan)`"))
  end
  return reconstruct(build(plan), inputs...)
end

# The form of a file if it has one, otherwise the plan
function loadfile(file::AbstractString, style::AbstractPlanStyle)
  dict = TOML.parsefile(file)
  return haskey(dict, "form") ? loadform(dict, style) : loadplan(dict, style)
end

function keptplan(style::AbstractPlanStyle, file::AbstractString)
  r = registry(style)
  key = (style, file)
  # The modification time before loading: if the file changes while it is loaded, the next call loads it again
  time = mtime(file)
  kept(entry) = !isnothing(entry) && entry[1] == time
  entry = lock(() -> get(r.plans, key, nothing), r.lock)
  kept(entry) && return entry[2]
  plan = loadfile(file, style)
  return lock(r.lock) do
    # Another task may have loaded the same file meanwhile: keep the first plan, so that the calls share its store
    entry = get(r.plans, key, nothing)
    kept(entry) && return entry[2]
    r.plans[key] = (time, plan)
    return plan
  end
end

"""
    emptycaches!(m::AbstractModality)

Remove all plans that the registry of `m` keeps for `reconstruct(m, name, data)`, with their plan stores and cached
results. Return `m`.
"""
function emptycaches!(style::AbstractPlanStyle)
  r = registry(style)
  lock(() -> empty!(r.plans), r.lock)
  return style
end

"""
    cachesize!(m::AbstractModality, n::Integer)

Keep at most `n` plans with their cached results in the registry of `m` for `reconstruct(m, name, data)`. The least
recently used plans beyond `n` are dropped right away; with `n = 0`, no plans are kept. Return `n`.
"""
function cachesize!(style::AbstractPlanStyle, n::Integer)
  n >= 0 || throw(ArgumentError("the number of kept plans must be nonnegative, got $n"))
  r = registry(style)
  lock(() -> resize!(r.plans; maxsize = n), r.lock)
  return n
end

"""
    options(plan::RecoPlan, path)

Return the types of parameters and algorithms of the registered modules of the plan's modality that fit the property
at `path` from `plan` (see [`getpath`](@ref)): the types without type parameters that are not abstract and of which a
plan can be set to the property. For a property that holds a vector of plans, and for a path that ends with an index,
the types that fit an entry. The modality is that of the root algorithm of the tree, see
[`modality`](@ref AbstractImageReconstruction.modality). Types are sorted by name.
"""
function options(plan::RecoPlan, path)
  steps = parsepath(path)
  holder, name, _ = walkpath(plan, steps)
  rootplan = root(plan)
  T = typeof(rootplan).parameters[1]
  m = T <: AbstractImageReconstructionAlgorithm ? modality(T) : nothing
  if isnothing(m)
    throw(ArgumentError("the root of the plan, a plan of $T, is no algorithm with a modality; options come from " *
                        "the registry of the modality"))
  end
  D = type(holder, name)
  E = elementbound(D)
  if last(steps) isa Integer || (typeintersect(D, PlanTarget) === Union{} && !isnothing(E))
    D = something(E, Any)
  end
  found = Any[]
  seen = Module[]
  foreach(mod -> collecttargets!(found, seen, mod), registeredmodules(m))
  result = Any[t for t in found if typeintersect(t, D) !== Union{}]
  return sort!(unique!(result); by = string)
end

function collecttargets!(found::Vector{Any}, seen::Vector{Module}, mod::Module)
  any(m -> m === mod, seen) && return found
  push!(seen, mod)
  for name in names(mod; all = true)
    startswith(string(name), "#") && continue
    isdefined(mod, name) || continue
    obj = getfield(mod, name)
    if obj isa Module
      obj !== mod && parentmodule(obj) === mod && collecttargets!(found, seen, obj)
    elseif obj isa Type && (obj isa DataType || obj isa UnionAll) && parentmodule(obj) === mod
      wrapper = Base.unwrap_unionall(obj)
      wrapper isa DataType && wrapper.name.wrapper === obj || continue
      obj <: PlanTarget && !isabstracttype(wrapper) && push!(found, obj)
    end
  end
  return found
end

"""
    testplans(m::AbstractModality)

Load every plan of the registry of `m`, save it, load it again and compare the saved files and the types of the
values. Forms are saved and loaded with their plans. Return `true`, or throw an `ArgumentError` that names the plan and
the problem. For the tests of packages:
`@test testplans(Radon())`.
"""
function testplans(style::AbstractPlanStyle)
  for name in RecoPlans(style)
    file = planfile(style, name)
    fail(message) = ArgumentError("plan `$name` of $(modalityname(modality(style))) ($file): $message")
    save(io, x) = x isa RecoForm ? saveForm(io, x, style) : savePlan(io, x, style)
    plan = try
      loadfile(file, style)
    catch err
      throw(fail("loading failed: " * sprint(showerror, err)))
    end
    first, again, second = try
      text = sprint(save, plan)
      again = plan isa RecoForm ? loadForm(IOBuffer(text), style) : loadPlan(IOBuffer(text), style)
      text, again, sprint(save, again)
    catch err
      throw(fail("saving and loading again failed: " * sprint(showerror, err)))
    end
    isequal(TOML.parse(first), TOML.parse(second)) ||
      throw(fail("the plan saved after loading it again differs:\n$first\nand\n$second"))
    for ((path, T), (_, S)) in zip(valuetypes(plan), valuetypes(again))
      T == S || throw(fail("the types of property `$path` or of its fields or elements differ after saving and " *
                           "loading again: $T and $S"))
    end
  end
  return true
end

# Paths and types of the set values of the plans of the tree of `plan`
function valuetypes(plan::RecoPlan)
  types = Pair{String, Any}[]
  foreachplan(plan) do p
    for name in propertynames(p)
      set = properties(p)[name].set
      ismissing(set) || set isa RecoPlan || push!(types, pathto(p, name) => valuetype(set))
    end
  end
  return types
end

# Type of `x` with the types of its elements and of the fields of immutable structs
function valuetype(x)
  T = typeof(x)
  if x isa Union{AbstractArray, Tuple}
    return x isa AbstractArray && isbitstype(eltype(x)) ? T : Any[T; map(valuetype, collect(x))]
  end
  (ismutable(x) || x isa Type || !isstructtype(T)) && return T
  return Any[T; Any[isdefined(x, i) ? valuetype(getfield(x, i)) : nothing for i in 1:fieldcount(T)]]
end
