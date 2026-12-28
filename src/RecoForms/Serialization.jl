# Form files: plan files with a table `form`

export saveForm, loadForm

const FORM_KEYS = ("label", "help", "entries", "custom")
const ENTRY_KEYS = ("key", "target", "label", "help", "group", "unit", "aliases", "limits", "choices")
const CHOICE_KEYS = ("name", "value")

"""
    saveForm(file::Union{AbstractString, IO}, form::RecoForm, style::AbstractPlanStyle = modality of the plan)

Save a form as a TOML file: the file of its plan, see [`savePlan`](@ref), with the table `form`.

```toml
modality = "Radon"
syntax = 1

[plan]
_type = "OurRadonReco.IterativeRadonAlgorithm"
# ...

[form]
label = "Iterative reconstruction"

[[form.entries]]
key = "iterations"
target = "reco.iterations"      # or a list of paths
label = "Iterations"
help = "More iterations give a sharper image with more noise."
group = "Solver"
limits = [1, 100]

[[form.entries]]
key = "preprocessing"
target = "pre"
label = "Averaging"

    [[form.entries.choices]]
    name = "Groups of frames"   # without a value: the part of the plan at the target

    [[form.entries.choices]]
    name = "Sliding"

        [form.entries.choices.value]
        _type = "SlidingRadon.SlidingAverageParameters"
        width = 3

[form.custom.viewer.iterations] # for the package `viewer`
widget = "slider"
```

- `key` and `target` are required, the other keys are those of [`FormEntry`](@ref) and [`RecoForm`](@ref).
- The value of a choice is written like the value of the property at the target; a plan is a table with `_type`. A
  choice without a value has the one that the property has in the plan, or in the plan of a choice of an earlier entry.
- The table `form.custom` holds any data.
"""
function saveForm(file::AbstractString, form::RecoForm, style::AbstractPlanStyle = planmodality(form.plan))
  text = sprint(io -> saveForm(io, form, style))
  write(file, text)
  return nothing
end
function saveForm(io::IO, form::RecoForm, style::AbstractPlanStyle = planmodality(form.plan))
  table = plantable(form.plan, style)
  ctx = PlanContext(style)
  entries = with(PLANCONTEXT => ctx) do
    Any[lowerentry(ctx, form, i) for i in eachindex(form.entries)]
  end
  formtable = TomlTable("entries" => entries)
  isnothing(form.label) || (formtable["label"] = form.label)
  isnothing(form.help) || (formtable["help"] = form.help)
  isempty(form.custom) || (formtable["custom"] = form.custom)
  # The plan first, and the keys of the form in their documented order
  printtable(io, table)
  println(io)
  order = ("_type", CHOICE_KEYS..., ENTRY_KEYS..., FORM_KEYS...)
  TOML.print(io, TomlTable("form" => formtable); sorted = true,
             by = k -> (something(findfirst(==(k), order), length(order) + 1), k))
  return nothing
end

# For `testplans`
valuetypes(form::RecoForm) = valuetypes(form.plan)

function lowerentry(ctx::PlanContext, form::RecoForm, i::Int)
  e = form.entries[i]
  table = TomlTable("key" => string(e.key), "target" => length(e.targets) == 1 ? only(e.targets) : e.targets)
  e.label == string(e.key) || (table["label"] = e.label)
  isnothing(e.help) || (table["help"] = e.help)
  isnothing(e.group) || (table["group"] = e.group)
  isnothing(e.unit) || (table["unit"] = e.unit)
  isempty(e.aliases) || (table["aliases"] = string.(e.aliases))
  isnothing(e.limits) || (table["limits"] = collect(Any, e.limits))
  isempty(e.choices) && return table
  plan, name, current = findtarget(form.plan, view(form.entries, 1:(i - 1)), first(e.targets))
  table["choices"] = map(e.choices) do (choicename, value)
    c = TomlTable("name" => choicename)
    value === current && return c
    at_choice = at(ctx, "form.$(e.key).$choicename")
    c["value"] = value isa RecoPlan ? lowerplan(at_choice, value) : lowervalue(at_choice, type(plan, name), value)
    return c
  end
  return table
end

"""
    loadForm(file::Union{AbstractString, IO}, style::AbstractPlanStyle)

Load a form from a TOML file written by [`saveForm`](@ref) for the modality of `style`. The plan and the plans and
values of choices are read as by [`loadPlan`](@ref), which loads the plan of a form file without the form.
"""
loadForm(file::AbstractString, style::AbstractPlanStyle) = open(io -> loadForm(io, style), file)
loadForm(io::IO, style::AbstractPlanStyle) = loadform(TOML.parse(io), style)

function loadform(dict::AbstractDict, style::AbstractPlanStyle)
  haskey(dict, "form") || throw(PlanError("", "the file has no table `form`; it is a plan, see `loadPlan`"))
  plan = loadplan(dict, style)
  table = formtable(dict["form"], "form", FORM_KEYS, ("entries",))
  table["entries"] isa AbstractVector || throw(PlanError("form.entries", "the entries are not a list of tables"))
  version = checkheader(dict, modality(style))
  entries = FormEntry[]
  for (i, raw) in enumerate(table["entries"])
    push!(entries, liftentry(style, version, plan, entries, raw, "form.entries[$i]"))
  end
  optional = (Symbol(k) => table[k] for k in ("label", "help", "custom") if haskey(table, k))
  return formerrors(() -> RecoForm(plan, entries; optional...), "form")
end

# Errors of the constructors of forms with the path in the file
function formerrors(f, path)
  try
    return f()
  catch err
    err isa Union{ArgumentError, MethodError, TypeError} || rethrow()
    throw(PlanError(path, err))
  end
end

function formtable(raw, path, allowed, required)
  raw isa AbstractDict || throw(PlanError(path, "expected a table"))
  for k in keys(raw)
    k in allowed || throw(PlanError("$path.$k", "unknown key `$k`; keys: " * join(map(k -> "`$k`", allowed), ", "),
                                    collect(String, allowed)))
  end
  for k in required
    haskey(raw, k) || throw(PlanError(path, "the key `$k` is missing"))
  end
  return raw
end

function liftentry(style, version, plan::RecoPlan, entries, raw, path)
  table = formtable(raw, path, ENTRY_KEYS, ("key", "target"))
  choices = Pair{String, Any}[]
  rawchoices = get(table, "choices", Any[])
  if !isempty(rawchoices)
    target = table["target"] isa AbstractVector ? first(table["target"]) : table["target"]
    found = findtarget(plan, entries, target)
    isnothing(found) && walkpath(plan, parsepath(target))
    holder, name, current = found
    for (i, c) in enumerate(rawchoices)
      choicepath = "$path.choices[$i]"
      formtable(c, choicepath, CHOICE_KEYS, ("name",))
      if haskey(c, "value")
        value = liftchoice(style, version, holder, name, c["value"], choicepath)
      else
        value = current
        ismissing(value) && throw(PlanError(choicepath, "the choice has no value and `$target` has none in the plan"))
      end
      push!(choices, c["name"] => value)
    end
  end
  optional = (Symbol(k) => table[k] for k in ("label", "help", "group", "unit", "aliases", "limits")
              if haskey(table, k))
  return formerrors(() -> FormEntry(table["key"], table["target"]; choices, optional...), path)
end

function liftchoice(style, version, holder::RecoPlan, name::Symbol, raw, path)
  ctx = PlanContext(style, version)
  value = with(PLANCONTEXT => ctx) do
    value = readproperty(at(ctx, path), holder, name, raw)
    value isa RecoPlan && setlinks!(ctx, value)
    value
  end
  warnrecovered(ctx)
  return value
end
