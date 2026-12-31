export FormEntry, RecoForm, RecoForms
@compat public choice, entries, defaulttext, label, helptext, custom

# A form is a list of settings of a plan for users who do not know the plan. The values are those of the plan; the form
# adds keys, texts, limits and choices. A choice can be a form with a plan and settings of its own, and choosing it puts
# this plan into the tree. A graphical display is up to other packages.

"""
    FormEntry(key, targets = string(key); label = string(key), help = nothing, group = nothing, unit = nothing,
              aliases = [], limits = nothing, choices = [])

A setting of a [`RecoForm`](@ref) with the name `key`. The name `cache` is not allowed: it is a keyword of `reconstruct`
itself. A property `cache` of the plan gets another key, such as `FormEntry(:solverCache, "solver.cache")`.

* `targets` is the path of the property in the plan (see [`getpath`](@ref)), or a vector of paths of properties that
  get the same value
* `label` and `help` are the texts for a user, `unit` is the unit of the value. In a form, `help` is the docstring of the
  field at the first target if it is not given (see [`fielddoc`](@ref)); such a text is not saved with the form
* `group` is the heading under which the setting is shown, together with the others of this group
* `aliases` are other keys for the setting
* `limits` are the smallest and the largest value of a number, or of the numbers of a tuple or vector
* `choices` are pairs of a name and a [`RecoForm`](@ref). Choosing one puts its plan at the target, and its entries
  become settings of the form. The targets of these entries are paths in the plan of the choice. A plan or parameters
  stand for a form without entries. A choice can also have a plain value, such as a type or a number. The name is a
  string, a symbol or an integer. A symbol and a string with the same text are the same name

# Example

```julia
groups = RecoForm(plan.pre, [FormEntry(:averages, "numAverages")]; help = "Averages groups of frames")
sliding = RecoForm(RecoPlan(SlidingAverageParameters), [FormEntry(:width)]; help = "Averages neighboring frames")
FormEntry(:preprocessing, "pre"; choices = ["Groups of frames" => groups, "Sliding" => sliding])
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
  choices::Vector{Pair{Any, Any}}
end
function FormEntry(key, targets = string(key); label = string(key), help = nothing, group = nothing, unit = nothing,
                   aliases = Symbol[], limits = nothing, choices = [])
  if any(k -> Symbol(k) === :cache, Any[key; aliases])
    throw(ArgumentError("a setting cannot have the key or alias `cache`, a keyword of `reconstruct` that keeps results " *
                        "for later calls; use another key, such as `solverCache`"))
  end
  targets = targets isa AbstractString ? [targets] : targets
  for (name, _) in choices
    name isa Union{AbstractString, Symbol, Integer} ||
      throw(ArgumentError("the name $(repr(name)) of a choice of `$key` must be a string, a symbol or an integer"))
  end
  choices = Pair{Any, Any}[choicename(name) => choicevalue(value) for (name, value) in choices]
  isempty(targets) && throw(ArgumentError("the setting `$key` has no target"))
  allunique(first.(choices)) || throw(ArgumentError("the names of the choices of `$key` must be unique"))
  if any(c -> containsplans(last(c)), choices)
    throw(ArgumentError("a choice of `$key` is a vector of plans; a choice is a value or a form with a single plan"))
  elseif length(targets) > 1 && any(c -> last(c) isa RecoForm, choices)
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

[`help`](@ref AbstractImageReconstruction.help) describes the settings and their choices.

`form.key` returns the value of the setting `key` in the plan, `missing` if it has none, and `form.key = value` sets it.
`form[:key]` does the same for a key in a variable. `keys(form)` and `haskey(form, key)` tell which settings exist with
the current choices, `pairs(form)` gives them with their values, and iterating over the form gives their entries, each
after the entry of its choice. For a setting with choices, the name of a choice sets its value.
[`build`](@ref) gives the algorithm.

`RecoPlan(form)` is the plan. `AbstractImageReconstruction.label` and `AbstractImageReconstruction.helptext` give the texts
for a user, and `AbstractImageReconstruction.custom` a dictionary that is saved and loaded with the form and not used
otherwise. It holds the data of other packages, each in a table with a name of its own. In this table, the key of a setting
names the data of the setting: `AbstractImageReconstruction.custom(form)["viewer"]["iterations"]`.

The choices of an entry can be forms with plans and entries of their own. The entries of the chosen form are active: they
are settings of this form too. A plan that is replaced by another choice keeps its values until it is chosen again.

Keys are unique among the entries that can be active together. The forms of the choices of one entry can have the same
key, which then stands for the same setting: its value is kept when the choice changes, unless it was not set or the new
entry does not take it. Use different keys for values that belong to one choice only.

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
    form = new(plan, FormEntry[withhelp(plan, e) for e in entries], label, help, custom)
    allkeys(form)
    entries = getfield(form, :entries)
    exchanged = [(e.key, only(e.targets)) for e in entries if any(c -> last(c) isa RecoForm, e.choices)]
    for e in entries, target in e.targets
      # Throws the error of the path in the plan
      walkpath(plan, parsepath(target))
      for (key, part) in exchanged
        isnothing(pathbelow(part, target)) ||
          throw(ArgumentError("the target `$target` of `$(e.key)` is in the part of the plan that the choices of " *
                              "`$key` exchange; add the entry to the forms of these choices"))
      end
    end
    return form
  end
  # A copy of `form` for a copy of its plan, in which steps may have been replaced since the form was checked
  RecoForm(form::RecoForm, plan::RecoPlan, entries::Vector{FormEntry}) =
    new(plan, entries, label(form), helptext(form), deepcopy(custom(form)))
end
# The entry with the docstring of its field in the plan as help, if it has no help
function withhelp(plan::RecoPlan, e::FormEntry)
  doc = isnothing(e.help) ? targetdoc(plan, e) : nothing
  return isnothing(doc) ? e : FormEntry(e.key, e.targets, e.label, doc, e.group, e.unit, e.aliases, e.limits, e.choices)
end
# The docstring of the field at the first target of an entry, `nothing` for an element of a vector
function targetdoc(plan::RecoPlan, e::FormEntry)
  steps = parsepath(first(e.targets))
  return last(steps) isa Symbol ? fielddoc(plan, steps) : nothing
end

# The properties of a form are its settings, so its fields have functions
"""
    RecoPlan(form::RecoForm)

The plan of the form, which holds the values of its settings: a change of the plan changes the form and the other way
around.
"""
RecoPlan(form::RecoForm) = getfield(form, :plan)
"""
    entries(form::RecoForm)

The entries of the form as they were given. Unlike `for e in form`, they do not depend on the current choices: the
entries of a choice are those of its form, `entries(last(e.choices[i]))`.
"""
entries(form::RecoForm) = getfield(form, :entries)
"""
    label(form::RecoForm)

The name of the form for a user, or `nothing`.
"""
label(form::RecoForm) = getfield(form, :label)
"""
    helptext(form::RecoForm)

The help text of the form, or `nothing`.
"""
helptext(form::RecoForm) = getfield(form, :help)
"""
    custom(form::RecoForm)

The dictionary with the data of other packages, which is saved and loaded with the form.
"""
custom(form::RecoForm) = getfield(form, :custom)

choicevalue(value) = (value = planvalue(value); value isa RecoPlan ? RecoForm(value, FormEntry[]) : value)
choicevalue(form::RecoForm) = form

# The forms of the choices of an entry
choiceforms(e::FormEntry) = RecoForm[last(c) for c in e.choices if last(c) isa RecoForm]

# The keys and aliases of a form and of the forms of its choices
function allkeys(form::RecoForm)
  keys = Symbol[]
  for e in entries(form)
    own = [e.key; e.aliases]
    nested = unique(reduce(vcat, map(allkeys, choiceforms(e)); init = Symbol[]))
    allunique(own) && isdisjoint(own, nested) && isdisjoint(keys, own) && isdisjoint(keys, nested) ||
      throw(ArgumentError("the keys and aliases of the settings that exist together must be unique, got " *
                          join([keys; own; nested], ", ")))
    append!(keys, own, nested)
  end
  return keys
end

function RecoForm(style::AbstractPlanStyle, name::AbstractString; kwargs...)
  form = loadForm(planfile(style, name), style)
  isempty(kwargs) || setAll!(form; kwargs...)
  return form
end

const FormInfo = @NamedTuple{name::String, label::String, help::String}

"""
    RecoForms(m::AbstractModality)

The forms in the registry of `m`, a vector with their names for [`RecoForm`](@ref) and `reconstruct`, labels and help
texts: `(name, label, help)`. It is printed as a table, with help texts cut to the width of the terminal.
"""
struct RecoForms{M <: AbstractModality} <: AbstractVector{FormInfo}
  modality::M
  forms::Vector{FormInfo}
end
function RecoForms(style::AbstractPlanStyle)
  found = FormInfo[]
  for name in RecoPlans(style)
    form = get(TOML.parsefile(planfile(style, name)), "form", nothing)
    isnothing(form) || push!(found, (; name, label = get(form, "label", name), help = get(form, "help", "")))
  end
  return RecoForms(modality(style), found)
end
Base.size(forms::RecoForms) = size(forms.forms)
Base.getindex(forms::RecoForms, i::Int) = forms.forms[i]
function Base.show(io::IO, ::MIME"text/plain", forms::RecoForms)
  print(io, length(forms), " form", length(forms) == 1 ? "" : "s", " for ", modalityname(forms.modality))
  names = [repr(f.name) for f in forms]
  widths = map(texts -> maximum(textwidth, texts; init = 0), (names, [f.label for f in forms]))
  room = get(io, :limit, false) ? displaysize(io)[2] - sum(widths) - 6 : typemax(Int)
  for (name, f) in zip(names, forms)
    print(io, "\n  ", rpad(name, widths[1]), "  ", rpad(f.label, widths[2]))
    help = textwidth(f.help) <= room ? f.help : room > 10 ? first(f.help, room - 3) * "..." : ""
    isempty(help) || muted(io, "  " * help)
  end
end

# The part of `path` below `target`, or `nothing`
function pathbelow(target::AbstractString, path::AbstractString)
  startswith(path, target * ".") && return path[(ncodeunits(target) + 2):end]
  return nothing
end

haskeyof(e::FormEntry, key) = e.key == Symbol(key) || Symbol(key) in e.aliases

# The active entries as tuples with the form that has the entry, the group, which is that of the choice if the entry has
# none, and the number of choices above the entry in this group
function activesettings!(found, form::RecoForm, group = nothing, level::Int = 0)
  for e in entries(form)
    any(target -> !isnothing(walkpath(RecoPlan(form), parsepath(target); strict = false)), e.targets) || continue
    owngroup = something(e.group, Some(group))
    ownlevel = owngroup == group ? level : 0
    push!(found, (form, e, owngroup, ownlevel))
    chosen = chosenform(form, e)
    isnothing(chosen) || activesettings!(found, chosen, owngroup, ownlevel + 1)
  end
  return found
end
activesettings(form::RecoForm) = activesettings!(Tuple{RecoForm, FormEntry, Union{Nothing, String}, Int}[], form)

# The form of the choice whose plan is at the target of an entry of `form`
function chosenform(form::RecoForm, e::FormEntry)
  forms = choiceforms(e)
  isempty(forms) && return nothing
  found = walkpath(RecoPlan(form), parsepath(only(e.targets)); strict = false)
  i = isnothing(found) ? nothing : findfirst(f -> RecoPlan(f) === last(found), forms)
  return isnothing(i) ? nothing : forms[i]
end

activeentries(form::RecoForm) = FormEntry[e for (_, e) in activesettings(form)]

Base.iterate(form::RecoForm, (entries, i) = (activeentries(form), 1)) =
  i > length(entries) ? nothing : (entries[i], (entries, i + 1))
Base.length(form::RecoForm) = length(activeentries(form))
Base.eltype(::Type{RecoForm}) = FormEntry
Base.keys(form::RecoForm) = Symbol[e.key for e in form]
Base.pairs(form::RecoForm) = Pair{Symbol, Any}[key => form[key] for key in keys(form)]
Base.haskey(form::RecoForm, key) = any(e -> haskeyof(e, key), form)

# All entries with the key or alias `key`, with the choices that make each one active
function entrieswith(form::RecoForm, key, choices = String[])
  found = Tuple{FormEntry, Vector{String}}[]
  for e in entries(form)
    haskeyof(e, key) && push!(found, (e, choices))
    for (name, value) in e.choices
      value isa RecoForm && append!(found, entrieswith(value, key, [choices; "$(e.key) = $(repr(name))"]))
    end
  end
  return found
end

# The active entry with the key, otherwise one that is not active
function findentry(form::RecoForm, key)
  for e in activeentries(form)
    haskeyof(e, key) && return e
  end
  found = entrieswith(form, key)
  isempty(found) || return first(first(found))
  names = rankednames(Symbol(key), allkeys(form))
  throw(PlanError(string(key), "the form has no setting `$key`" * availabletext(names), string.(names)))
end

function inactivetext(form::RecoForm, e::FormEntry)
  choices = [join(choices, " and ") for (_, choices) in entrieswith(form, e.key)]
  return any(isempty, choices) ? "does not exist in the current plan" : "exists only with " * join(choices, " or ")
end

# The properties of an entry that are part of the plan, with their plans and values
function targets(form::RecoForm, e::FormEntry)
  for (holder, other) in activesettings(form)
    other === e || continue
    return filter(!isnothing, map(target -> walkpath(RecoPlan(holder), parsepath(target); strict = false), e.targets))
  end
  return []
end

isactive(form::RecoForm, e::FormEntry) = any(other -> other === e, activeentries(form))

# The value of an entry in the plan, `missing` if it has none or if the entry is not active
function getvalue(form::RecoForm, e::FormEntry)
  found = targets(form, e)
  return isempty(found) ? missing : last(first(found))
end
Base.getindex(form::RecoForm, key::Symbol) = getvalue(form, findentry(form, key))
Base.getproperty(form::RecoForm, name::Symbol) = form[name]
Base.propertynames(form::RecoForm) = keys(form)

"""
    choice(form::RecoForm, key)

The name of the choice whose value the setting `key` has, or `nothing` if it has another value. A choice with a form is
recognized by the plan of the form, not by the values in it.
"""
choice(form::RecoForm, key) = choice(form, findentry(form, key))
function choice(form::RecoForm, e::FormEntry)
  value = getvalue(form, e)
  i = findfirst(c -> last(c) isa RecoForm ? RecoPlan(last(c)) === value : isequal(last(c), value), e.choices)
  return isnothing(i) ? nothing : first(e.choices[i])
end

# Set the value of an entry in the plan, for the name of a choice the value of this choice. An error is a `PlanError` with
# the key as path, and nothing changes then. If entries of the new choice have the key and the label of one of the previous
# choice, they get the value that was set for it.
function setvalue!(form::RecoForm, e::FormEntry, value)
  value = chosenvalue(e, value)
  value isa RecoForm && (value = RecoPlan(value))
  fail(text) = throw(PlanError(string(e.key), "$(e.label) $text"))
  found = targets(form, e)
  isempty(found) && fail(inactivetext(form, e))
  # A text that is no choice is a wrong name, also for a property that takes any value
  if value isa AbstractString && !isempty(e.choices) && !any(c -> last(c) isa AbstractString, e.choices)
    (plan, name, _) = first(found)
    fail(expectation(e, type(plan, name), value))
  end
  planned = planvalue(value)
  for (plan, name, _) in found
    acceptsvalue(plan, name, planned) || fail(expectation(e, type(plan, name), value))
  end
  if !isnothing(e.limits) && value isa Union{Real, Tuple{Vararg{Real}}, AbstractVector{<:Real}} &&
     !all(x -> e.limits[1] <= x <= e.limits[2], value)
    fail("must lie between $(e.limits[1]) and $(e.limits[2]), got $value")
  end
  previous = nestedvalues(form, e)
  try
    update!(RecoPlan(form)) do changes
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
  keepvalues!(form, e, previous)
  return form
end

# The entries of the chosen form of `e` with the values that were set for them, the name for a choice
function nestedvalues(form::RecoForm, e::FormEntry)
  values = Pair{FormEntry, Any}[]
  chosen = isempty(choiceforms(e)) ? nothing : chosenform(first(holders(form, e)), e)
  isnothing(chosen) && return values
  for (_, nested) in activesettings(chosen)
    plan, name, value = first(targets(chosen, nested))
    (ismissing(value) || isderived(plan, name)) && continue
    push!(values, nested => something(choice(chosen, nested), Some(value)))
  end
  return values
end

# Set the values of the previous choice in the entries of the new one with the same key and label, outer choices first. A
# different label means another setting, such as `rho`, which is a step size for one solver and a penalty for another.
function keepvalues!(form::RecoForm, e::FormEntry, previous)
  chosen = isempty(previous) ? nothing : chosenform(first(holders(form, e)), e)
  isnothing(chosen) && return form
  for (old, value) in previous
    value isa RecoPlan && continue
    i = findfirst(nested -> nested.key == old.key && nested.label == old.label, activeentries(chosen))
    isnothing(i) && continue
    try
      setvalue!(chosen, activeentries(chosen)[i], value)
    catch err
      # The entry keeps its own value
      err isa PlanError || rethrow()
    end
  end
  return form
end
holders(form::RecoForm, e::FormEntry) = [holder for (holder, other) in activesettings(form) if other === e]
Base.setindex!(form::RecoForm, value, key::Symbol) = (setvalue!(form, findentry(form, key), value); form)
function Base.setproperty!(form::RecoForm, name::Symbol, value)
  form[name] = value
  return value
end

# What a property of type `t` takes, in words for users who do not know types
function expectation(e::FormEntry, t, value)
  got = sprint(show, value; context = :limit => true)
  t = nonmissingtype(Base.nonnothingtype(t))
  lists = filter(s -> s <: AbstractVector, Base.uniontypes(t))
  elements = Union{map(s -> s isa UnionAll ? s.var.ub : eltype(s), lists)...}
  example(T) = "Did you mean $(T <: t ? "$T(...)" : "[$T(...)]")?"
  isobjecttype(T) = T isa Type && !isabstracttype(T) && T <: Union{t, elements}
  if isobjecttype(value)
    # A type in place of an object, such as `CGNRSpec` for `CGNRSpec()`
    got = "the type $got. $(example(value))"
  elseif value isa AbstractVector && any(isobjecttype, value)
    T = value[findfirst(isobjecttype, value)]
    got = "a list with the type $T. $(example(T))"
  elseif value isa elements
    got *= ". Did you mean [$got]?"
  elseif !isempty(lists) && value isa AbstractVector && isempty(value)
    got = "an empty list without a type. Use `missing` for the default"
  end
  if !isempty(e.choices)
    same = findfirst(c -> value isa AbstractString && lowercase(string(first(c))) == lowercase(value), e.choices)
    isnothing(same) || (got *= ". Did you mean $(repr(first(e.choices[same])))?")
    objects = t !== Any && typeintersect(t, PlanTarget) !== Union{} ? " or an object of type $(typeintersect(t, PlanTarget))" : ""
    return "must be one of " * join(map(c -> repr(first(c)), e.choices), ", ") * "$objects, got $got"
  end
  kind(s) = s <: Integer ? "whole number" : "number"
  t === Union{} && return "cannot be $got"
  t <: Bool && return "must be true or false, got $got"
  t <: Real && return "must be a $(kind(t)), got $got"
  t <: AbstractString && return "must be a text, got $got"
  if t <: Tuple{Vararg{Real}}
    return "must be $(isconcretetype(t) ? "$(fieldcount(t)) " : "")$(kind(eltype(t)))s, got $got"
  end
  t <: AbstractVector{<:Real} && return "must be a list of $(kind(eltype(t)))s, got $got"
  isempty(lists) || return "must be a list, got $got"
  return "cannot be $got"
end

function chosenvalue(e::FormEntry, value)
  name = choicename(value)
  i = findfirst(c -> isequal(first(c), name) && (first(c) isa Bool) == (name isa Bool), e.choices)
  return isnothing(i) ? value : last(e.choices[i])
end
# A symbol and a string are the same name
choicename(name) = name isa Symbol ? String(name) : name

# The error `err` of the plan with the keys of the form instead of paths
function formerror(form::RecoForm, err::PlanError)
  key = keyof(form, err.path)
  involved = unique(filter(!isnothing, map(name -> keyof(form, name), err.names)))
  isnothing(key) && length(involved) == 1 && (key = only(involved))
  isnothing(key) || return PlanError(key, err.cause, filter(!=(key), involved))
  return PlanError("", err.cause, isempty(involved) && !isempty(err.path) ? [err.path] : involved)
end

# The key of the active entry with the property at `path`: with the path as target, or with the closest plan above it
function keyof(form::RecoForm, path::AbstractString)
  key, len = nothing, -1
  for (holder, e) in activesettings(form), target in e.targets
    target = fullpath(holder, target)
    (target == path || !isnothing(pathbelow(target, path))) && length(target) > len || continue
    key, len = string(e.key), length(target)
  end
  return key
end

# The path from the root of the plan of a target of a form
fullpath(form::RecoForm, target::AbstractString) = pathstring(vcat(pathsteps(RecoPlan(form)), parsepath(target)))

"""
    setAll!(form::RecoForm; kwargs...)
    setAll!(form::RecoForm, settings::AbstractDict)

Set several settings of a form by their keys or aliases. Choices with forms are set first, then the other settings, so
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
  done = FormEntry[]
  function apply(key, value)
    e = findentry(form, key)
    any(other -> other === e, done) &&
      throw(PlanError(string(e.key), "the setting is given twice, by its key and an alias"))
    push!(done, e)
    if skip && !isactive(form, e)
      trial || @warn "The keyword `$(e.key)` is skipped: $(e.label) $(inactivetext(form, e))"
      return nothing
    end
    # The trial leaves a plan given as value outside of the tree of the copy
    setvalue!(form, e, trial && value isa RecoPlan ? copytree(value) : value)
  end
  # Plans before values and outer plans first, since they decide which entries are active
  settings = collect(settings)
  while true
    found = Tuple{Int, Int}[]
    for (i, (key, value)) in enumerate(settings), (holder, e) in activesettings(form)
      haskeyof(e, key) && givesplan(e, value) || continue
      push!(found, (length(parsepath(fullpath(holder, first(e.targets)))), i))
    end
    isempty(found) && break
    key, value = popat!(settings, last(minimum(found)))
    collecting(() -> apply(key, value))
  end
  for (key, value) in settings
    collecting(() -> apply(key, value))
  end
  return errors
end

givesplan(e::FormEntry, value) = (value = chosenvalue(e, value); value isa RecoForm || isplankeyword(value))

# Whether `key` belongs to a step that was replaced by another plan: it is a setting without choices above it that has no
# property, or one of the choices of an entry with a plan that is none of the choices
isreplaced(form::RecoForm, key::Symbol) =
  any(((_, choices),) -> isempty(choices), entrieswith(form, key)) ||
  any(e -> form[e.key] isa RecoPlan && isnothing(choice(form, e)) && any(f -> key in allkeys(f), choiceforms(e)), form)

# Set the keywords of `reconstruct`: the keys of the form and, for other names, the properties of the plan. Plans before
# values, since a plan replaces the values within it. The keys of the choices of a part that was replaced by another plan,
# such as the iterations of a solver of the user, are properties of this plan too. After an error the form can have some
# of the values.
function setkeywords!(form::RecoForm, kws::Vector{Pair{Symbol, Any}})
  errors = PlanError[]
  collecting(f) = try
    f()
  catch err
    err isa PlanErrors || rethrow()
    append!(errors, err.errors)
  end
  known = allkeys(form)
  givesplans((k, v)) = k in known ? any(((e, _),) -> givesplan(e, v), entrieswith(form, k)) : isplankeyword(v)
  for plans in (true, false)
    given = filter(kw -> givesplans(kw) == plans, kws)
    ofplan((k, _)) = !(k in known) || !plans && !haskey(form, k) && isreplaced(form, k)
    others = filter(ofplan, given)
    collecting(() -> setsettings!(form, filter(!ofplan, given), true))
    names = allnames(RecoPlan[RecoPlan(form)], true)
    for (k, _) in others
      k in names && continue
      similar = similarnames(k, [known; names])
      @warn "The keyword `$k` is skipped: neither the form nor its plan has it" *
            (isempty(similar) ? "" : "; did you mean " * join(map(n -> "`$n`", similar), ", ", " or ") * "?")
    end
    collecting(() -> setkeywords!(RecoPlan(form), filter(((k, _),) -> k in names, others)))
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
    return build(RecoPlan(form))
  catch err
    err isa PlanErrors || rethrow()
    throw(PlanErrors(map(e -> formerror(form, e), err.errors)))
  end
end

"""
    copy(form::RecoForm)

Copy a form with its plan and the forms of its choices, see [`copy`](@ref copy(::RecoPlan)).
"""
function Base.copy(form::RecoForm)
  copies = IdDict{RecoPlan, RecoPlan}()
  for tree in [RecoPlan(form); map(root, choiceplans(form))]
    haskey(copies, tree) && continue
    olds, news = RecoPlan[], RecoPlan[]
    foreachplan(p -> push!(olds, p), tree)
    foreachplan(p -> push!(news, p), copy(tree))
    foreach((p, q) -> copies[p] = q, olds, news)
  end
  return withplans(form, copies)
end
choiceplans(form::RecoForm) =
  RecoPlan[p for e in entries(form) for f in choiceforms(e) for p in [RecoPlan(f); choiceplans(f)]]

# The form with the plans that `copies` has for its own
function withplans(form::RecoForm, copies)
  copied(e) = Pair{Any, Any}[name => value isa RecoForm ? withplans(value, copies) : value
                             for (name, value) in e.choices]
  copied_entries = [FormEntry(e.key, e.targets, e.label, e.help, e.group, e.unit, e.aliases, e.limits, copied(e))
                    for e in entries(form)]
  return RecoForm(form, copies[RecoPlan(form)], copied_entries)
end

Base.show(io::IO, form::RecoForm) =
  print(io, "RecoForm(", join(map(e -> e.key, entries(form)), ", "), ")")
function Base.show(io::IO, ::MIME"text/plain", form::RecoForm)
  print(io, "RecoForm")
  isnothing(label(form)) || print(io, " \"", label(form), "\"")
  settings = activesettings(form)
  print(io, " with ", length(settings), " settings")
  isnothing(helptext(form)) || muted(io, "\n" * helptext(form))
  # Settings without a group before the first heading
  for group in sort!(unique(getindex.(settings, 3)); by = !isnothing)
    isnothing(group) || printstyled(io, "\n", group; bold = true)
    # The settings of a choice are indented below it
    foreach(((_, e, g, level),) -> g == group && showentry(io, form, e, level), settings)
  end
end

function missingtext(form::RecoForm, e::FormEntry)
  plan, name, _ = first(targets(form, e))
  name in requiredmissing(plan) && return "missing (required)"
  default = defaulttext(form, e)
  return isnothing(default) || !isempty(e.choices) ? "default" : "$default (default)"
end

"""
    defaulttext(form::RecoForm, key)

The default of the setting `key` as text, as it is written in the definition of the parameters, such as `"1.0"` or
`"NoNormalization()"`. It applies while the setting is `missing`. `nothing` if the setting is required, if its default is
not known, or if it does not exist with the current choices.
"""
defaulttext(form::RecoForm, key) = defaulttext(form, findentry(form, key))
function defaulttext(form::RecoForm, e::FormEntry)
  found = targets(form, e)
  isempty(found) && return nothing
  plan, name, _ = first(found)
  return get(something(fielddefaults(typeof(plan).parameters[1]), (;)), name, nothing)
end

# The value of an entry as text, the name for a choice
function valuetext(form::RecoForm, e::FormEntry)
  name = choice(form, e)
  value = getvalue(form, e)
  return !isnothing(name) ? repr(name) : ismissing(value) ? missingtext(form, e) :
         value isa RecoPlan ? "custom" : repr(value; context = :limit => true)
end

function showentry(io::IO, form::RecoForm, e::FormEntry, level::Int)
  print(io, "\n  ", "  "^level, e.key, " = ", valuetext(form, e))
  # The first sentence of the help for a setting without a label
  described = e.label == string(e.key) && !isnothing(e.help)
  muted(io, "  # " * (described ? first(split(e.help, r"\.(\s|$)")) : e.label))
  isnothing(e.unit) || muted(io, " in " * e.unit)
  isnothing(e.limits) || muted(io, ", $(e.limits[1]) to $(e.limits[2])")
  isempty(e.choices) || muted(io, ": " * join(map(repr, first.(e.choices)), ", "))
end

include("Help.jl")
include("Serialization.jl")
