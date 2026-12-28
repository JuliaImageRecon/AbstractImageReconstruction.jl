include("../../literate/example/example_include_all.jl") #hide

# # Define a Form
# A `RecoPlan` has every parameter of an algorithm, in the nesting of the code. A `RecoForm` is a list of the settings
# that matter to a user, with texts that need no knowledge of the code. [Forms, Plans and Algorithms](../../explanation/layers.md)
# explains how the two relate.

# ## Writing the entries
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

# ## Choosing keys
# - Use the name of the property as key, unless several properties of the plan have this name or it needs knowledge of the
#   code. The keywords of `reconstruct` are then the same for the form and the plan.
# - A key exists once in a form. If properties of the same name need different values, give each one its own key. If they
#   always have the same value, give one entry several targets.
# - Limits are a sensible range for a user. What cannot work at all is rejected by the `@validate` block of the parameters,
#   which also holds for plans.
# - Leave out what is rarely needed. It can still be set as a property of the plan, see [Reconstruct by Name](by_name.md).

# [Show a Form in a Frontend](frontend.md) uses the texts, groups and units of the entries.
