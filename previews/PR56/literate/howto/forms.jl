include("../../literate/example/example_include_all.jl") #hide

# # Define a Form
# A `RecoPlan` has every parameter of an algorithm, in the nesting of the code. A `RecoForm` is a list of the settings
# that matter to a user, with texts that need no knowledge of the code, and with choices that exchange parts of the plan. [Forms, Plans and Algorithms](../../explanation/layers.md)
# explains how the two relate.

# ## Writing the entries
# A form has a plan and an entry per setting. An entry has a key and the path of the property. Texts, a group, limits and
# choices are optional. Without a help text, the entry has the docstring of the field, see [`fielddoc`](@ref AbstractImageReconstruction.fielddoc):
plan = RecoPlan(Radon(), "iterative"; frames = collect(1:3), shape = size(images)[1:3], angles)
form = RecoForm(plan, [
  FormEntry(:iterations, "reco.iterations"; label = "Iterations", group = "Solver", limits = (1, 50),
    help = "More iterations give a sharper image with more noise."),
  FormEntry(:averages, "pre.numAverages"; label = "Averaged frames", limits = (1, 3)),
]; label = "Iterative reconstruction")

# The settings are also the keywords of `reconstruct`. Its keyword `cache` keeps results for later calls, so `cache` cannot be
# a key. A property of this name gets another one, such as `FormEntry(:solverCache, "solver.cache")`.

# ## Setting values
# The form holds no values of its own, it reads and writes the plan. The settings are properties of the form, which the
# REPL completes after `form.` and the tab key:
form.iterations = 5
plan.reco.iterations

# `form[key]` does the same for a key in a variable, as in a frontend. `setAll!` sets several settings. It checks all of
# them before it sets the first one. Errors have the key of the setting as path, so that a frontend can show them at its
# input:
try
  setAll!(form; iterations = 100, averages = "many")
catch err
  showerror(stdout, err)
end

# ## Exchanging parts of the plan
# A step with alternatives becomes an entry with choices. Each choice is a form of its own: a plan for the step, and entries
# whose paths start at this plan. Here the direct reconstruction has two methods, and only one of them has a window:
direct = RecoPlan(Radon(), "direct"; frames = collect(1:3))
shape_entry = FormEntry(:shape; label = "Image size", unit = "voxels")
angles_entry = FormEntry(:angles; label = "Angles of the views", unit = "rad")
window = FormEntry(:window; label = "Window", choices = ["Hann" => :hann, "None" => :ramlak])
filtered = RecoForm(direct.reco, [window, shape_entry, angles_entry]; help = "Sharp edges, amplifies noise.")
unfiltered = RecoForm(RecoPlan(RadonBackprojectionParameters), [shape_entry, angles_entry]; help = "Blurred.")
methods_form = RecoForm(direct, [
  FormEntry(:method, "reco"; label = "Method", choices = ["Filtered" => filtered, "Unfiltered" => unfiltered])])

# The name of a choice puts its plan at the target, and the entries of its form become settings:
setAll!(methods_form; shape = size(images)[1:3], angles)
methods_form.method = "Unfiltered"
methods_form

# Both forms have the keys `shape` and `angles`, so these settings kept their values. The window has its value again when the
# first method is chosen again.
#
# - A plan or parameters can be given instead of a form if an alternative has no settings to show.
# - The choices can have entries with choices themselves.
# - A choice can stand for a plain value that needs a name, like those of the window.

# ## Building the algorithm
# `build` gives the algorithm. Its errors have the keys as paths too. An error in a property that the form does not have
# has an empty path and the path of the property in `names`:
algo = build(form)
size(reconstruct(algo, sinograms))

# ## Saving and loading forms
# The file of a form is the file of its plan with a table `form`. Plans of choices are part of the file, so it depends on
# no other files:
saveForm(stdout, form)

# `RecoForms(Radon())` lists the forms in the folders of the registry with their labels. `RecoForm(Radon(), name)` loads a
# form by its name, and `RecoPlan(Radon(), name)` loads the plan of the same file with all its properties.

# ## Choosing keys
# - Use the name of the property as key, unless several properties of the plan have this name or it needs knowledge of the
#   code. The keywords of `reconstruct` are then the same for the form and the plan.
# - A key stands for one setting. If properties of the same name need different values, give each one its own key. If they
#   always have the same value, give one entry several targets.
# - The forms of two choices share a key and a label if they mean the same to the user. The value is then kept when the
#   choice changes. With another key or label the values are separate, for example a parameter `rho` that is a step size
#   in one method and a penalty in the other.
# - Limits are a sensible range for a user. What cannot work at all is rejected by the `@validate` block of the parameters,
#   which also holds for plans.
# - Leave out what is rarely needed. It can still be set as a property of the plan, see [Reconstruct by Name](by_name.md).

# [Show a Form in a Frontend](frontend.md) uses the texts, groups and units of the entries.
