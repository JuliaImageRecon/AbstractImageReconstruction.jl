export setAll!

keywordpairs(kwargs) = Pair{Symbol, Any}[Symbol(k) => v for (k, v) in pairs(kwargs)]

"""
    setAll!(plan::RecoPlan; kwargs...)
    setAll!(plan::RecoPlan, dict::AbstractDict)
    setAll!(plan::RecoPlan, name::Symbol, value)

Set properties of the tree of `plan` with keywords, given as keyword arguments, as a `Dict` with `Symbol` or `String`
keys, or as one name and value.

- A flat keyword sets every property of that name in the tree, but not properties of the same name below it.
- A `NamedTuple` for a property that holds a plan applies to that subtree only, again with these rules:
  `setAll!(plan; high = (; iterations = 3))`. For any other property it is a value; for a missing property whose type
  does not take a `NamedTuple` it is an error.
- Plans and parameters (converted with [`toPlan`](@ref)) replace subtrees. A plan that is already part of a tree in
  another place, or given for two keywords, is an error; give a `copy`. If several properties of the name take the
  plan, the first one gets the plan (the one that holds it already, if any) and the others get copies.
- The order of the keywords does not matter: first values that are plans or parameters are set, then flat values, then
  nested ones, level by level. So the more specific keyword wins, and names are looked up in the tree that the plans
  and parameters give.
- A name that exists nowhere in the tree is skipped with a warning that suggests similar names, so that one set of
  keywords can serve several plans. A value that fits none of the properties of its name is an error; properties that
  the value does not fit are skipped.

All keywords are checked before the first one is set: on errors, thrown together as [`PlanErrors`](@ref), nothing
changes. Listeners are notified once all keywords are set.
"""
setAll!(plan::RecoPlan; kwargs...) = setkeywords!(plan, keywordpairs(kwargs), true)
setAll!(plan::RecoPlan, dict::AbstractDict) = setkeywords!(plan, keywordpairs(dict), true)
setAll!(plan::RecoPlan, name::Symbol, value) = setkeywords!(plan, Pair{Symbol, Any}[name => value], true)

function setkeywords!(plan::RecoPlan, kws::Vector{Pair{Symbol, Any}}, deep::Bool)
  isempty(kws) && return plan
  # Apply the keywords to a copy first, so that an error changes nothing
  trial = copytree(root(plan))
  steps = pathsteps(plan)
  scope = isempty(steps) ? trial : last(walkpath(trial, steps))
  try
    applykeywords!(scope, kws, deep, true)
    applykeywords!(plan, kws, deep, false)
  catch err
    err isa PlanError || rethrow()
    throw(PlanErrors([err]))
  end
  return plan
end

isplankeyword(v) = v isa RecoPlan || v isa PlanTarget ||
  (v isa AbstractVector && !isempty(v) && !isbitstype(eltype(v)) && all(x -> x isa Union{RecoPlan, PlanTarget}, v))

function applykeywords!(plan::RecoPlan, kws, deep::Bool, trial::Bool)
  update!(plan) do changes
    scopes = RecoPlan[plan]
    errors = PlanError[]
    applyplans!(changes, errors, scopes, kws, deep, trial)
    for depth in 1:keyworddepth(kws)
      applyvalues!(changes, errors, scopes, kws, deep, trial, depth, 1)
    end
    isempty(errors) || throw(PlanErrors(errors))
  end
  return plan
end

keyworddepth(kws) = maximum(((k, v),) -> v isa NamedTuple ? 1 + keyworddepth(keywordpairs(v)) : 1, kws; init = 1)

# Properties of the name in the scopes: in the whole subtrees if `deep`, but not below a property of the name
function matches(scopes::Vector{RecoPlan}, name::Symbol, deep::Bool)
  result = Tuple{RecoPlan, Symbol}[]
  addmatches!(p) = begin
    haskey(properties(p), name) && !any(m -> m[1] === p, result) && push!(result, (p, name))
    deep || return nothing
    for n in propertynames(p)
      n === name || foreach(addmatches!, plansin(properties(p)[n].set))
    end
  end
  foreach(addmatches!, scopes)
  return result
end

function allnames(scopes::Vector{RecoPlan}, deep::Bool)
  names = Symbol[]
  for scope in scopes
    if deep
      foreachplan(p -> append!(names, propertynames(p)), scope)
    else
      append!(names, propertynames(scope))
    end
  end
  return unique(names)
end

# In `setAll!` an unknown name is a warning, in `RecoPlan(T; kwargs...)` an error, as for other constructors
function skipunknown(errors, scopes, name, deep, trial)
  deep || return push!(errors, unknownname(scopes, name, deep))
  trial || @warn "The keyword `$name` is skipped: $(unknownname(scopes, name, deep).cause)"
  return nothing
end

function unknownname(scopes, name, deep)
  similar = similarnames(name, allnames(scopes, deep))
  where = isnothing(parent(first(scopes))) ? "the plan" : "`$(pathto(first(scopes)))`"
  text = "no property `$name` in $where" * (isempty(similar) ? "" : "; did you mean " *
    join(map(n -> "`$n`", similar), ", ", " or ") * "?")
  return PlanError(pathto(first(scopes), name), text, String.(similar))
end

function nofit(ms, name, value)
  paths = String[pathto(p, n) for (p, n) in ms]
  return PlanError(first(paths), "a value of type $(typeof(value)) fits none of the properties `$name`: " *
                   join(map(n -> "`$n`", paths), ", "), paths)
end

# The value of a plan keyword for one property: the given plans at their first use, otherwise copies. In the trial
# on a copy of the tree, always copies.
function keywordplan(v, used::Ref{Bool}, trial::Bool)
  fresh = trial || used[]
  used[] = true
  fresh || return v
  return v isa RecoPlan ? copytree(v) : map(x -> x isa RecoPlan ? copytree(x) : x, v)
end

function applyplans!(changes::Changes, errors::Vector{PlanError}, scopes::Vector{RecoPlan}, kws, deep::Bool,
                     trial::Bool)
  for (k, v) in kws
    isplankeyword(v) || continue
    ms = matches(scopes, k, deep)
    isempty(ms) && (skipunknown(errors, scopes, k, deep, trial); continue)
    used = Ref(false)
    given = planvalue(v)
    # A plan given for the property that holds it stays there
    if given isa RecoPlan && !isnothing(parent(given))
      sort!(ms; by = m -> !(m[1] === parent(given) && m[2] === parentproperty(given)))
    end
    count = 0
    for (p, n) in ms
      acceptsvalue(p, n, given) || continue
      value = keywordplan(given, used, trial)
      # The trial uses copies; the plans given are checked where they are inserted
      trial || checkinsertion(p, n, value)
      assign!(changes, p, n, checkvalue(p, n, value))
      count += 1
    end
    count == 0 && push!(errors, nofit(ms, k, v))
  end
  for (k, v) in kws
    v isa NamedTuple || continue
    ms = matches(scopes, k, deep)
    # Unknown names are reported with the values
    isempty(ms) && continue
    subs = RecoPlan[properties(p)[n].set for (p, n) in ms if properties(p)[n].set isa RecoPlan]
    others = [(p, n) for (p, n) in ms if !(properties(p)[n].set isa RecoPlan)]
    if isempty(subs) && !any(((p, n),) -> acceptsvalue(p, n, v), others)
      paths = String[pathto(p, n) for (p, n) in ms]
      push!(errors, PlanError(first(paths), "`$k` holds no plan for the keywords $(keys(v)), and its type does not " *
                              "take a NamedTuple", paths))
    end
    isempty(subs) || applyplans!(changes, errors, subs, keywordpairs(v), deep, trial)
  end
  return changes
end

function applyvalues!(changes::Changes, errors::Vector{PlanError}, scopes::Vector{RecoPlan}, kws, deep::Bool,
                      trial::Bool, depth::Int, level::Int)
  for (k, v) in kws
    isplankeyword(v) && continue
    ms = matches(scopes, k, deep)
    if isempty(ms)
      level == depth && skipunknown(errors, scopes, k, deep, trial)
      continue
    end
    if v isa NamedTuple && level < depth
      subs = RecoPlan[properties(p)[n].set for (p, n) in ms if properties(p)[n].set isa RecoPlan]
      isempty(subs) || applyvalues!(changes, errors, subs, keywordpairs(v), deep, trial, depth, level + 1)
    elseif level == depth
      count = 0
      for (p, n) in ms
        v isa NamedTuple && properties(p)[n].set isa RecoPlan && continue
        acceptsvalue(p, n, v) || continue
        assign!(changes, p, n, checkvalue(p, n, v))
        count += 1
      end
      count == 0 && !(v isa NamedTuple) && push!(errors, nofit(ms, k, v))
    end
  end
  return changes
end
