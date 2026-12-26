export FormEntry, RecoForm
@compat public getvalue, setvalue!, helptext, settings, apply!, script

# A form lists the settings of a plan that a user should see. It has no values of its own: it reads and writes the plan.
# How a form is displayed is up to other packages.

"""
    FormEntry(key, path = string(key); label, help, unit = "", limits = nothing, step = nothing, choices = nothing,
              widget = nothing)

A setting of a [`RecoForm`](@ref): the property at `path` of the plan, under the name `key`.

* `label` and `help` describe it, by default with the key and the docstring of the field
* `unit` is only displayed, the value has the unit of the plan
* `limits` and `step` bound a number
* `choices` are pairs of a name and a value, which can also be a plan
* `widget` is a hint for the display, such as `:penalty`
"""
struct FormEntry
  key::Symbol
  path::String
  label::String
  help::Union{Nothing, String}
  unit::String
  limits::Union{Nothing, Tuple{Float64, Float64}}
  step::Union{Nothing, Float64}
  choices::Union{Nothing, Vector{Pair{String, Any}}}
  widget::Union{Nothing, Symbol}
end
function FormEntry(key::Symbol, path = string(key); label = string(key), help = nothing, unit = "", limits = nothing,
                   step = nothing, choices = nothing, widget = nothing)
  limits = isnothing(limits) ? nothing : Float64.(limits)
  choices = isnothing(choices) ? nothing : Pair{String, Any}[name => value for (name, value) in choices]
  return FormEntry(key, path, label, help, unit, limits, step, choices, widget)
end

"""
    RecoForm(plan::RecoPlan, name, entries)
    RecoForm(plan::RecoPlan, name)

A form for `plan`, the plan called `name`. Without `entries`, it has every property that is a number, a `Bool` or a `String`, a
name that occurs several times in the plan with its path as key, such as `first_iterations`.

`form[key]` and `form[key] = value` read and write a setting. A key the form does not have is an error. If the plan
rejects a value, it stays as it was and a `PlanError` with the path is thrown.
"""
struct RecoForm{P <: RecoPlan}
  plan::P
  name::String
  entries::Vector{FormEntry}
  function RecoForm(plan::P, name, entries::Vector{FormEntry}) where {P <: RecoPlan}
    keys = map(e -> e.key, entries)
    allunique(keys) || throw(ArgumentError("the keys of a form must be unique, got $(join(keys, ", "))"))
    for e in entries
      getpath(plan, e.path) # throws for a path that does not exist
    end
    return new{P}(plan, name, entries)
  end
end
RecoForm(plan::RecoPlan, name) = RecoForm(plan, name, collectentries(plan, countnames!(Dict{Symbol, Int}(), plan)))

const PlainValue = Union{Real, AbstractString, Symbol}
function collectentries(plan::RecoPlan, counts, prefix = "", entries = FormEntry[])
  for name in propertynames(plan)
    value = getproperty(plan, name)
    path = prefix * string(name)
    if value isa RecoPlan
      collectentries(value, counts, path * ".", entries)
    elseif value isa PlainValue
      key = counts[name] == 1 ? name : Symbol(replace(path, "." => "_"))
      push!(entries, FormEntry(key, path))
    end
  end
  return entries
end

function entry(form::RecoForm, key::Symbol)
  i = findfirst(e -> e.key == key, form.entries)
  isnothing(i) && throw(ArgumentError("the form has no `$key`, it has $(join(map(e -> e.key, form.entries), ", "))"))
  return form.entries[i]
end

"""
    getvalue(form, entry)

The value of an entry in the plan, `missing` if it is not set.
"""
getvalue(form::RecoForm, e::FormEntry) = getpath(form.plan, e.path)

"""
    setvalue!(form, entry, value)

Set the value of an entry in the plan. A number outside of the limits of the entry is an `ArgumentError`.
"""
function setvalue!(form::RecoForm, e::FormEntry, value)
  if !isnothing(e.limits) && value isa Real && !(e.limits[1] <= value <= e.limits[2])
    throw(ArgumentError("`$(e.key)` lies between $(e.limits[1]) and $(e.limits[2]), got $value"))
  end
  setpath!(form.plan, e.path, value)
  return form
end
Base.getindex(form::RecoForm, key::Symbol) = getvalue(form, entry(form, key))
Base.setindex!(form::RecoForm, value, key::Symbol) = (setvalue!(form, entry(form, key), value); value)

"The help of an entry: its own, or the docstring of the field"
helptext(form::RecoForm, e::FormEntry) = something(e.help, fielddoc(form.plan, e.path), Some(nothing))

"""
    settings(form)

The settings with a value, as pairs of a path and the value. With the name of the plan, they describe the plan the user made.
"""
settings(form::RecoForm) = [e.path => getvalue(form, e) for e in form.entries if !ismissing(getvalue(form, e))]

"""
    apply!(form, settings) -> skipped

Set the pairs of a path and a value of [`settings`](@ref). Returns the paths that the plan does not have or whose value it
rejects.
"""
function apply!(form::RecoForm, settings)
  skipped = String[]
  for (path, value) in settings
    try
      setpath!(form.plan, path, value)
    catch e
      e isa PlanError || rethrow()
      push!(skipped, path)
    end
  end
  return skipped
end

"""
    script(form; call = "reconstruct", data = "data")

The settings as a call with keywords, such as `reconstruct("ossart", data; iterations = 3)`. Names that occur at several
places of the plan are nested.
"""
function script(form::RecoForm; call = "reconstruct", data = "data")
  counts = countnames!(Dict{Symbol, Int}(), form.plan)
  keywords = map(settings(form)) do (path, value)
    parts = split(path, '.')
    counts[Symbol(last(parts))] == 1 && return "$(last(parts)) = $(repr(value))"
    foldr((name, inner) -> "$name = (; $inner)", parts[1:(end - 1)]; init = "$(last(parts)) = $(repr(value))")
  end
  return "$call(\"$(form.name)\", $data;\n    $(join(keywords, ",\n    ")))"
end
function countnames!(counts, plan::RecoPlan)
  for name in propertynames(plan)
    counts[name] = get(counts, name, 0) + 1
    value = getproperty(plan, name)
    value isa RecoPlan && countnames!(counts, value)
  end
  return counts
end
