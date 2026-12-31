include("../../literate/example/example_include_all.jl") #hide
using AbstractImageReconstruction: choice, custom, defaulttext, entries, helptext #hide

# # Show a Form in a Frontend
# A `RecoForm` holds what a graphical interface or a server needs to show the settings of a reconstruction, and it takes the
# values that a user enters. This page shows the parts without a GUI package.

form = RecoForm(Radon(), "direct"; shape = (32, 32, 32), angles)
nothing #hide

# ## Listing the inputs
# Iterating over a form gives the settings that exist with the current choices. The fields of a [`FormEntry`](@ref) hold the
# texts, the unit, the group, the limits and the choices. `form[key]` is the value, `missing` if it is not set, and
# `AbstractImageReconstruction.choice(form, key)` is the name of the current choice, `nothing` if the value is none of them:
function listinputs(form)
  for entry in form
    entry.key == :angles && continue
    unit = isnothing(entry.unit) ? "" : " ($(entry.unit))"
    value = something(choice(form, entry.key), form[entry.key])
    println(entry.label, unit, ": ", value)
  end
end
listinputs(form)

# ## Taking input
# `form[key] = value` sets a value, a choice by its name. An error is a [`PlanError`](@ref) with the key as `path`, and a text
# for the user as `cause`. The form keeps its old value:
method, averages = (only(entry for entry in form if entry.key == key) for key in (:method, :averages))
error = try
  form[averages.key] = 1000
catch err
  err
end
error.path => error.cause

# If all inputs arrive together, as from a web page, `setAll!` takes them as a dictionary. It throws one
# [`PlanErrors`](@ref) with all errors and changes nothing in this case. Unlike `reconstruct`, it takes only the keys of the
# form, so nobody can set a property that the form does not show:
errors = try
  setAll!(form, Dict("averages" => 1000, "shape" => "small", "solver" => "FISTA"))
catch err
  err.errors
end
[e.path => e.cause for e in errors]

# Some combinations are only rejected in building the algorithm. `build(form)` throws `PlanErrors` too. An empty path belongs
# to the whole form, and `names` holds the keys that are involved, or the path of a property that the form does not show.

# ## Following changes
# The values are in the plan, so an input follows its setting with a listener on the plan, see
# [Observe and Link Properties](observing.md):
on(value -> println("averages: ", value), RecoPlan(form), only(averages.targets))
form.averages = 5;

# ## Following choices
# A choice can be a form with settings of its own. After a change, other entries are active and the inputs are listed again.
# Settings with the same key and label keep their value:
form.method = "Back projection"
listinputs(form)

# A frontend can show what a choice brings before it is made. The value of the choice is a [`RecoForm`](@ref) with its own
# settings and a text, `AbstractImageReconstruction.helptext(form)`:
for (name, value) in method.choices
  println(name, ": ", helptext(value), " Settings: ", join((entry.label for entry in value), ", "))
end

# To create the inputs of all choices once and only show or hide them, use `AbstractImageReconstruction.entries`. It does not
# depend on the current choices. `entries(form)` gives the entries of the form, and `entries(value)` those of a choice.

# ## Showing defaults
# A setting without a value uses the default of the parameters. `AbstractImageReconstruction.defaulttext(form, key)` is this
# default as it is written in their definition, for example as a placeholder. It is `nothing` if there is none:
[entry.key => defaulttext(form, entry.key) for entry in entries(form)]

# ## Adding data for the display
# Data that only one frontend needs, such as the kind of an input, belong into the dictionary
# `AbstractImageReconstruction.custom(form)`: in a table with the name of the frontend, and there under the key of the setting. They are saved with the form and not read by the package. In the file:
# ```toml
# [form.custom.viewer.averages]
# widget = "slider"
# ```
custom(form)["viewer"] = Dict("averages" => Dict("widget" => "slider"))
custom(form)["viewer"]["averages"]["widget"]

# ## Editing the whole plan
# An expert view edits the plan of the form, `RecoPlan(form)`, directly. `propertynames`, [`fielddoc`](@ref AbstractImageReconstruction.fielddoc) and
# [`options`](@ref) give the properties, their docstrings and the types that fit. Both views stay the same, because the form
# holds no values of its own:
RecoPlan(form).pre.numAverages = 2
form.averages
