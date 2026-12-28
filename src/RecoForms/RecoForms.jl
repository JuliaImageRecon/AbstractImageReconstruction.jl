export FormEntry, RecoForm, RecoForms
@compat public getvalue, setvalue!, isactive, choice

# A form is a list of settings of a plan for users who do not know the plan. The values are those of the plan; the form
# adds keys, texts, limits and choices. The plans of the choices are trees of their own, and choosing one puts it into the
# plan. A graphical display is up to other packages.

"""
    FormEntry(key, targets = string(key); label = string(key), help = nothing, group = nothing, unit = nothing,
              aliases = [], limits = nothing, choices = [])

A setting of a [`RecoForm`](@ref) with the name `key`.

* `targets` is the path of the property in the plan (see [`getpath`](@ref)), or a vector of paths of properties that
  get the same value
* `label` and `help` are the texts for a user, `unit` is the unit of the value
* `group` is the heading under which the setting is shown, together with the others of this group
* `aliases` are other keys for the setting
* `limits` are the smallest and the largest value of a number, or of the numbers of a tuple or vector
* `choices` are pairs of a name and a plan or parameters. Choosing one replaces the part of the plan at the target. The
  settings of the plans of all choices can be targets of other entries. A choice can also have a plain value, such as a
  type or a number

# Example

```julia
FormEntry(:preprocessing, "pre"; choices = ["Groups of frames" => plan.pre, "Sliding" => SlidingAverageParameters()])
FormEntry(:averages, "pre.numAverages")   # a setting of the first choice
FormEntry(:width, "pre.width")            # a setting of the second one
```
"""
struct FormEntry
  key::Symbol
  targets::Vector{String}
  label::String
  help::Union{Nothing, String}
  group::Union{Nothing, String}
  unit::Union{Nothing, String}
  aliases::Vector{Symbol}
  limits::Union{Nothing, Tuple{Real, Real}}
  choices::Vector{Pair{String, Any}}
end
function FormEntry(key, targets = string(key); label = string(key), help = nothing, group = nothing, unit = nothing,
                   aliases = Symbol[], limits = nothing, choices = Pair{String, Any}[])
  targets = targets isa AbstractString ? [targets] : targets
  choices = Pair{String, Any}[name => planvalue(value) for (name, value) in choices]
  isempty(targets) && throw(ArgumentError("the setting `$key` has no target"))
  allunique(first.(choices)) || throw(ArgumentError("the names of the choices of `$key` must be unique"))
  if any(c -> containsplans(last(c)), choices)
    throw(ArgumentError("a choice of `$key` is a vector of plans; a choice is a value or a single plan"))
  elseif length(targets) > 1 && any(c -> last(c) isa RecoPlan, choices)
    throw(ArgumentError("the setting `$key` has choices with plans, so it needs a single target"))
  end
  if !isnothing(limits) && !(length(limits) == 2 && limits[1] <= limits[2])
    throw(ArgumentError("the limits of `$key` are the smallest and the largest value, got $limits"))
  end
  limits = isnothing(limits) ? nothing : Tuple(limits)
  return FormEntry(Symbol(key), targets, label, help, group, unit, Symbol[Symbol(a) for a in aliases], limits, choices)
end

"""
    RecoForm(plan::RecoPlan, entries; label = nothing, help = nothing, custom = Dict())
    RecoForm(m::AbstractModality, name::AbstractString; kwargs...)

A form with the settings `entries`, a vector of [`FormEntry`](@ref), for `plan`. The second method loads the form `name`
of the registry of `m`, or the form file at the path `name`, with [`loadForm`](@ref) and sets the keywords with
[`setAll!`](@ref).

`form.key` returns the value of the setting `key` in the plan, `missing` if it has none, and `form.key = value` sets it.
`form[:key]` does the same for a key in a variable. For a setting with choices, the name of a choice sets its value.
[`build`](@ref) gives the algorithm.

`form.plan` and `form.entries` are the plan and the entries, `form.label` and `form.help` the texts for a user. The
dictionary `form.custom` is saved and loaded with the form and not used otherwise. It holds the data of other packages,
each in a table with a name of its own. In this table, the key of a setting names the data of the setting:
`form.custom["viewer"]["iterations"]`.

A form holds several trees: `plan`, and the plans of the choices that are not chosen. Choosing one puts it into `plan` at
the target of the entry, and the plan that was there leaves it with its values, until it is chosen again. Settings whose
target is not part of `plan` are not active, see [`isactive`](@ref AbstractImageReconstruction.isactive).

Errors name settings instead of paths: the `path` of a [`PlanError`](@ref) is the key of the setting. It is empty for an
error in a property that the form does not have; `names` then holds the path.
"""
struct RecoForm
  plan::RecoPlan
  entries::Vector{FormEntry}
  label::Union{Nothing, String}
  help::Union{Nothing, String}
  custom::Dict{String, Any}
  function RecoForm(plan::RecoPlan, entries; label = nothing, help = nothing, custom = Dict{String, Any}())
    keys = reduce(vcat, [[e.key; e.aliases] for e in entries]; init = Symbol[])
    allunique(keys) || throw(ArgumentError("the keys and aliases of a form must be unique, got $(join(keys, ", "))"))
    reserved = intersect(keys, fieldnames(RecoForm))
    isempty(reserved) || throw(ArgumentError("`$(first(reserved))` is a field of a form and cannot be a key or alias"))
    for e in entries, target in e.targets
      # Throws the error of the path in the plan
      isnothing(findtarget(plan, entries, target)) && walkpath(plan, parsepath(target))
    end
    return new(plan, collect(FormEntry, entries), label, help, custom)
  end
end
function RecoForm(style::AbstractPlanStyle, name::AbstractString; kwargs...)
  form = loadForm(planfile(style, name), style)
  isempty(kwargs) || setAll!(form; kwargs...)
  return form
end

"""
    RecoForms(m::AbstractModality)

The forms in the registry of `m`: their names for [`RecoForm`](@ref) and `reconstruct`, labels and help texts.
"""
function RecoForms(style::AbstractPlanStyle)
  found = @NamedTuple{name::String, label::String, help::String}[]
  for name in RecoPlans(style)
    form = get(TOML.parsefile(planfile(style, name)), "form", nothing)
    isnothing(form) || push!(found, (; name, label = get(form, "label", name), help = get(form, "help", "")))
  end
  return found
end

# The part of `path` below `target`, or `nothing`
function pathbelow(target::AbstractString, path::AbstractString)
  startswith(path, target * ".") && return path[(ncodeunits(target) + 2):end]
  return nothing
end

# The plan, name and value of the property at `path` in `plan` or in the plan of a choice, or `nothing`
function findtarget(plan::RecoPlan, entries, path::AbstractString)
  found = walkpath(plan, parsepath(path); strict = false)
  isnothing(found) || return found
  for e in entries, (_, value) in e.choices
    value isa RecoPlan || continue
    rest = pathbelow(only(e.targets), path)
    isnothing(rest) && continue
    found = walkpath(value, parsepath(rest); strict = false)
    isnothing(found) || return found
  end
  return nothing
end

findkey(form::RecoForm, key) = findfirst(e -> e.key == Symbol(key) || Symbol(key) in e.aliases, form.entries)

function findentry(form::RecoForm, key)
  i = findkey(form, key)
  isnothing(i) || return form.entries[i]
  names = rankednames(Symbol(key), map(e -> e.key, form.entries))
  throw(PlanError(string(key), "the form has no setting `$key`" * availabletext(names), string.(names)))
end

# The properties of an entry that are part of the plan, with their plans and values
targets(form::RecoForm, e::FormEntry) =
  filter(!isnothing, map(target -> walkpath(form.plan, parsepath(target); strict = false), e.targets))

"""
    isactive(form, entry)

Whether a target of the [`FormEntry`](@ref) is part of the plan. A target within the plan of a choice is part of it
while the choice is chosen.
"""
isactive(form::RecoForm, e::FormEntry) = !isempty(targets(form, e))

"""
    getvalue(form, entry)

The value of an entry in the plan, `missing` if it has none or if the entry is not active. The same as `form.key`.
"""
function getvalue(form::RecoForm, e::FormEntry)
  found = targets(form, e)
  return isempty(found) ? missing : last(first(found))
end
Base.getindex(form::RecoForm, key::Symbol) = getvalue(form, findentry(form, key))
Base.getproperty(form::RecoForm, name::Symbol) = name in fieldnames(RecoForm) ? getfield(form, name) : form[name]
Base.propertynames(form::RecoForm) =
  Symbol[(e.key for e in form.entries if isactive(form, e))...; fieldnames(RecoForm)...]

"""
    choice(form, entry)

The name of the choice whose value the plan has, or `nothing` if it has another value. A choice with a plan is
recognized by this plan, not by its values.
"""
function choice(form::RecoForm, e::FormEntry)
  value = getvalue(form, e)
  i = findfirst(c -> last(c) isa RecoPlan ? last(c) === value : isequal(last(c), value), e.choices)
  return isnothing(i) ? nothing : first(e.choices[i])
end

"""
    setvalue!(form, entry, value)

Set the value of an entry in the plan, for the name of a choice the value of this choice. The same as
`form.key = value`. An error is a [`PlanError`](@ref) with the key of the entry as path: the entry is not active, the
value is outside of the limits, or the plan rejects it. Nothing changes then.
"""
function setvalue!(form::RecoForm, e::FormEntry, value)
  value = chosenvalue(e, value)
  fail(text) = throw(PlanError(string(e.key), "$(e.label) $text"))
  found = targets(form, e)
  isempty(found) && fail("does not exist with the current choices")
  planned = planvalue(value)
  for (plan, name, _) in found
    acceptsvalue(plan, name, planned) || fail(expectation(e, type(plan, name), value))
  end
  if !isnothing(e.limits) && value isa Union{Real, Tuple{Vararg{Real}}, AbstractVector{<:Real}} &&
     !all(x -> e.limits[1] <= x <= e.limits[2], value)
    fail("must lie between $(e.limits[1]) and $(e.limits[2]), got $value")
  end
  try
    update!(form.plan) do changes
      for (i, (plan, name, _)) in enumerate(found)
        # A plan can only be at one place of the tree
        v = checkvalue(plan, name, planvalue(i > 1 && value isa RecoPlan ? copytree(value) : value))
        checkinsertion(plan, name, v)
        assign!(changes, plan, name, v)
      end
    end
  catch err
    err isa PlanError || rethrow()
    throw(formerror(form, err))
  end
  return form
end
Base.setindex!(form::RecoForm, value, key::Symbol) = (setvalue!(form, findentry(form, key), value); form)
function Base.setproperty!(form::RecoForm, name::Symbol, value)
  name in fieldnames(RecoForm) && throw(ArgumentError("the field `$name` of a form cannot be set"))
  form[name] = value
  return value
end

# What a property of type `t` takes, in words for users who do not know types
function expectation(e::FormEntry, t, value)
  got = sprint(show, value; context = :limit => true)
  isempty(e.choices) || return "must be one of " * join(map(c -> repr(first(c)), e.choices), ", ") * ", got $got"
  t = nonmissingtype(Base.nonnothingtype(t))
  kind(s) = s <: Integer ? "whole number" : "number"
  t === Union{} && return "cannot be $got"
  t <: Bool && return "must be true or false, got $got"
  t <: Real && return "must be a $(kind(t)), got $got"
  t <: AbstractString && return "must be a text, got $got"
  if t <: Tuple{Vararg{Real}}
    return "must be $(isconcretetype(t) ? "$(fieldcount(t)) " : "")$(kind(eltype(t)))s, got $got"
  end
  t <: AbstractVector{<:Real} && return "must be a list of $(kind(eltype(t)))s, got $got"
  return "cannot be $got"
end

function chosenvalue(e::FormEntry, value)
  i = value isa AbstractString ? findfirst(c -> first(c) == value, e.choices) : nothing
  return isnothing(i) ? value : last(e.choices[i])
end

# The error `err` of the plan with the keys of the form instead of paths
function formerror(form::RecoForm, err::PlanError)
  key = keyof(form, err.path)
  involved = unique(filter(!isnothing, map(name -> keyof(form, name), err.names)))
  isnothing(key) && length(involved) == 1 && (key = only(involved))
  isnothing(key) || return PlanError(key, err.cause, filter(!=(key), involved))
  return PlanError("", err.cause, isempty(involved) && !isempty(err.path) ? [err.path] : involved)
end

# The key of the entry with the property at `path`: with the path as target, or with the closest plan above it
function keyof(form::RecoForm, path::AbstractString)
  key, len = nothing, -1
  for e in form.entries, target in e.targets
    (target == path || !isnothing(pathbelow(target, path))) && length(target) > len || continue
    key, len = string(e.key), length(target)
  end
  return key
end

"""
    setAll!(form::RecoForm; kwargs...)
    setAll!(form::RecoForm, settings::AbstractDict)

Set several settings of a form by their keys or aliases. Choices with plans are set first, then the other settings, so
the order does not matter. All settings are checked before the first one is set: on errors, thrown together as
[`PlanErrors`](@ref) with the keys as paths, nothing changes. Unlike for a plan, an unknown key is an error.
"""
setAll!(form::RecoForm; kwargs...) = setsettings!(form, keywordpairs(kwargs), false)
setAll!(form::RecoForm, settings::AbstractDict) = setsettings!(form, keywordpairs(settings), false)

# With `skip`, settings that are not active are skipped with a warning
function setsettings!(form::RecoForm, settings, skip::Bool)
  for (target, trial) in ((copy(form), true), (form, false))
    errors = PlanError[]
    applysettings!(target, errors, settings, trial, skip)
    isempty(errors) || throw(PlanErrors(errors))
  end
  return form
end

function applysettings!(form::RecoForm, errors::Vector{PlanError}, settings, trial::Bool, skip::Bool)
  collecting(f) = try
    f()
  catch err
    err isa PlanError || rethrow()
    push!(errors, err)
    nothing
  end
  found = Tuple{FormEntry, Any}[]
  for (key, value) in settings
    e = collecting(() -> findentry(form, key))
    isnothing(e) && continue
    if any(((other, _),) -> other === e, found)
      push!(errors, PlanError(string(e.key), "the setting is given twice, by its key and an alias"))
      continue
    end
    value = chosenvalue(e, value)
    # The trial leaves a plan given as value outside of the tree of the copy
    push!(found, (e, trial && value isa RecoPlan && !any(c -> last(c) === value, e.choices) ? copytree(value) : value))
  end
  # Plans before values, outer plans before those within them
  depth(e) = length(parsepath(first(e.targets)))
  sort!(found; by = ((e, value),) -> value isa Union{RecoPlan, PlanTarget} ? depth(e) : typemax(Int))
  for (e, value) in found
    if skip && !isactive(form, e)
      trial || @warn "The keyword `$(e.key)` is skipped: $(e.label) does not exist with the current choices"
    else
      collecting(() -> setvalue!(form, e, value))
    end
  end
  return errors
end

# Set the keywords of `reconstruct`: the keys of the form and, for other names, the properties of the plan. Plans before
# values, since a plan replaces the values within it. After an error the form can have some of the values.
function setkeywords!(form::RecoForm, kws::Vector{Pair{Symbol, Any}})
  errors = PlanError[]
  collecting(f) = try
    f()
  catch err
    err isa PlanErrors || rethrow()
    append!(errors, err.errors)
  end
  settings = filter(((k, _),) -> !isnothing(findkey(form, k)), kws)
  others = filter(((k, _),) -> isnothing(findkey(form, k)), kws)
  givesplan((k, v)) = isplankeyword(chosenvalue(findentry(form, k), v))
  for plans in (true, false)
    collecting(() -> setsettings!(form, filter(kw -> givesplan(kw) == plans, settings), true))
    names = allnames(RecoPlan[form.plan], true)
    given = filter(((_, v),) -> isplankeyword(v) == plans, others)
    for (k, _) in given
      k in names && continue
      similar = similarnames(k, [map(e -> e.key, form.entries); names])
      @warn "The keyword `$k` is skipped: neither the form nor its plan has it" *
            (isempty(similar) ? "" : "; did you mean " * join(map(n -> "`$n`", similar), ", ", " or ") * "?")
    end
    collecting(() -> setkeywords!(form.plan, filter(((k, _),) -> k in names, given)))
  end
  isempty(errors) || throw(PlanErrors(errors))
  return form
end

"""
    build(form::RecoForm)

Build the plan of the form, see [`build`](@ref). The errors have the keys of the form as paths.
"""
function build(form::RecoForm)
  try
    return build(form.plan)
  catch err
    err isa PlanErrors || rethrow()
    throw(PlanErrors(map(e -> formerror(form, e), err.errors)))
  end
end

"""
    copy(form::RecoForm)

Copy a form with its plan and the plans of its choices, see [`copy`](@ref copy(::RecoPlan)).
"""
function Base.copy(form::RecoForm)
  plans = RecoPlan[last(c) for e in form.entries for c in e.choices if last(c) isa RecoPlan]
  copies = IdDict{RecoPlan, RecoPlan}()
  for tree in [form.plan; map(root, plans)]
    haskey(copies, tree) && continue
    olds, news = RecoPlan[], RecoPlan[]
    foreachplan(p -> push!(olds, p), tree)
    foreachplan(p -> push!(news, p), copy(tree))
    foreach((p, q) -> copies[p] = q, olds, news)
  end
  copied(e) = Pair{String, Any}[name => value isa RecoPlan ? copies[value] : value for (name, value) in e.choices]
  entries = [FormEntry(e.key, e.targets, e.label, e.help, e.group, e.unit, e.aliases, e.limits, copied(e))
             for e in form.entries]
  return RecoForm(copies[form.plan], entries; form.label, form.help, form.custom)
end

Base.show(io::IO, form::RecoForm) =
  print(io, "RecoForm(", join(map(e -> e.key, form.entries), ", "), ")")
function Base.show(io::IO, ::MIME"text/plain", form::RecoForm)
  print(io, "RecoForm")
  isnothing(form.label) || print(io, " \"", form.label, "\"")
  print(io, " with ", length(form.entries), " settings")
  isnothing(form.help) || muted(io, "\n" * form.help)
  # Settings without a group before the first heading
  for group in sort!(unique(map(e -> e.group, form.entries)); by = !isnothing)
    entries = filter(e -> e.group == group && isactive(form, e), form.entries)
    isnothing(group) || isempty(entries) || printstyled(io, "\n", group; bold = true)
    foreach(e -> showentry(io, form, e), entries)
  end
end

function missingtext(form::RecoForm, e::FormEntry)
  plan, name, _ = first(targets(form, e))
  name in requiredmissing(plan) && return "missing (required)"
  default = get(something(fielddefaults(typeof(plan).parameters[1]), Dict()), name, nothing)
  return isnothing(default) || !isempty(e.choices) ? "default" : "$default (default)"
end

function showentry(io::IO, form::RecoForm, e::FormEntry)
  name = choice(form, e)
  value = getvalue(form, e)
  text = !isnothing(name) ? repr(name) : ismissing(value) ? missingtext(form, e) :
         value isa RecoPlan ? "custom" : repr(value; context = :limit => true)
  print(io, "\n  ", e.key, " = ", text)
  muted(io, "  # " * e.label)
  isnothing(e.unit) || muted(io, " in " * e.unit)
  isnothing(e.limits) || muted(io, ", $(e.limits[1]) to $(e.limits[2])")
  isempty(e.choices) || muted(io, ": " * join(map(repr, first.(e.choices)), ", "))
end

include("Serialization.jl")
