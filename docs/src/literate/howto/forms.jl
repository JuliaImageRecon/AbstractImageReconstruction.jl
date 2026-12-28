include("../../literate/example/example_include_all.jl") #hide

# # Forms
# A `RecoPlan` has every parameter of an algorithm, in the nesting of the code. A `RecoForm` is a list of the settings
# that matter to a user, with texts that need no knowledge of the code. It is used from scripts and as the base of a
# graphical interface.

# ## Defining a form
# A form has a plan and an entry per setting. An entry has a key and the path of the property. Texts, a group, limits and
# choices are optional:
plan = RecoPlan(Radon(), "iterative"; frames = collect(1:3), shape = size(images)[1:3], angles, eltype = eltype(sinograms))
form = RecoForm(plan, [
  FormEntry(:iterations, "reco.iterations"; label = "Iterations", group = "Solver", limits = (1, 50),
    help = "More iterations give a sharper image with more noise."),
  FormEntry(:regularization, "reco.reg"; label = "Regularization", group = "Solver",
    choices = ["Weak" => [L2Regularization(0.001)], "Strong" => [L2Regularization(0.1)]]),
  FormEntry(:preprocessing, "pre"; label = "Preprocessing", choices = [
    "Single frames" => plan.pre, "Averages" => RadonPreprocessingParameters(frames = collect(1:3), numAverages = 3)]),
  FormEntry(:averages, "pre.numAverages"; label = "Averaged frames", limits = (1, 3)),
]; label = "Iterative reconstruction")

# ## Setting values
# The form holds no values of its own, it reads and writes the plan. The settings are properties of the form, which the
# REPL completes after `form.` and the tab key. A choice is set by its name:
form.iterations = 5
form.regularization = "Strong"
plan.reco.reg

# A choice can be a plan, which then replaces the subplan. The form keeps the plans of all choices, so their values are
# there again when switching back:
form.averages = 1
form.preprocessing = "Averages"
form.averages
#-
form.preprocessing = "Single frames"
form.averages

# `form[key]` does the same for a key in a variable, as in a frontend. `setAll!` sets several settings. It checks all of them before it sets the first one. Errors have the key of the
# setting as path, so that a frontend can show them at its input:
try
  setAll!(form; iterations = 100, averages = "many", preprocessing = "Averages")
catch err
  showerror(stdout, err)
end

# ## Building the algorithm
# `build` gives the algorithm. Its errors have the keys as paths too. An error in a property that the form does not have
# has an empty path and the path of the property in `names`:
algo = build(form)
size(reconstruct(algo, sinograms))

# ## Saving and loading forms
# The file of a form is the file of its plan with a table `form`. Plans of choices are part of the file, so it depends on
# no other files:
saveForm(stdout, form)

# `forms(Radon())` lists the forms in the folders of the registry with their labels. `RecoForm(Radon(), name)` loads a
# form by its name, and `RecoPlan(Radon(), name)` loads the plan of the same file with all its properties.

# ## Reconstructing by name
# `reconstruct(Radon(), name, data; kwargs...)` takes the keys of the form as keywords. A name that the form does not have
# is a property of the plan, so the properties that a form leaves out can still be set. Choices are set before the other
# keywords. A keyword is skipped with a warning if neither the form nor the plan has it, or if its setting does not exist
# with the current choices. So one set of keywords can serve several forms:
file = joinpath(mktempdir(), "iterative.toml")
saveForm(file, form)
img = reconstruct(Radon(), file, sinograms; iterations = 2, regularization = "Weak", solver = CGNR, averages = 3,
  preprocessing = "Averages")
size(img)

# ## Displaying a form
# A frontend goes through `form.entries`. The fields of a `FormEntry` hold the texts, the unit, the group, the limits and
# the choices,
# and these functions give the state:
map(form.entries) do entry
  (entry.label, AbstractImageReconstruction.isactive(form, entry), AbstractImageReconstruction.choice(form, entry),
   AbstractImageReconstruction.getvalue(form, entry))
end

# An entry is not active while its target is not part of the plan, for example a setting of an algorithm that is not
# chosen.

# Data of a frontend, such as the kind of an input, belongs into `form.custom`, in a table named after the frontend and
# with the keys of the settings. It is saved with the form and not read by the package:
form = RecoForm(plan, form.entries; form.label, custom = Dict("viewer" => Dict("iterations" => Dict("widget" => "slider"))))
form.custom["viewer"]["iterations"]["widget"]
