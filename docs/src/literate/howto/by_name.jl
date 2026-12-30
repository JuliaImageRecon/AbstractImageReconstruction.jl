include("../../literate/example/example_include_all.jl") #hide

# # Reconstruct by Name
# A reconstruction package keeps its reconstructions under names, in the registry of its imaging modality. The modality of
# the example package is `Radon()`. Other packages have their own, and may offer the functions of this page without it as an
# argument.

# ## Finding a reconstruction
# `RecoForms` lists the names with a short description:
RecoForms(Radon())

# A form shows the settings, their current values, and their limits or choices. Settings marked as required need a value:
form = RecoForm(Radon(), "iterative")

# `help` describes every setting and what each choice does, also the choices that are not chosen. With a key, it describes
# this setting only:
AbstractImageReconstruction.help(Radon(), "iterative", :iterations)

# ## Reconstructing with keywords
# The settings are the keywords of `reconstruct`:
image = reconstruct(Radon(), "iterative", sinograms; shape = (32, 32, 32), angles, iterations = 10)
size(image)

# Later calls are faster if the package caches expensive results, such as an operator: they are used again as long as the
# settings and data they depend on stay the same. They need memory until `emptycaches!(Radon())` is called, see
# [Register Plans and Forms](registering.md).

# The same can be done step by step, for example to look at the settings before the reconstruction. The REPL completes the
# settings after `form.` and the tab key:
form.shape = (32, 32, 32)
form.angles = angles
form.iterations = 20
form.iterations
#-
image = reconstruct(build(form), sinograms)
size(image)

# The figure shows slice `z = 12` of the first frame: the phantom and the reconstruction.
fig = Figure()
plot_image(fig[1, 1], images[:, :, 12, 1]; title = "Phantom", colorrange = (0, 1))
plot_image(fig[1, 2], image[:, :, 12, 1]; title = "Reconstruction", colorrange = (0, 1))
resize_to_layout!(fig)
fig

# ## Exchanging a step
# Some settings are a choice between methods, given by its name. What only the chosen method has is indented below it:
form = RecoForm(Radon(), "direct"; shape = (32, 32, 32), angles)

# Another method can have other settings. The back projection has no window, while the size of the image is a setting of both
# and keeps its value:
form.method = "Back projection"
form

# The same with keywords, whose order does not matter:
image = reconstruct(Radon(), "direct", sinograms; shape = (32, 32, 32), angles, window = "None",
  method = "Filtered back projection")
size(image)

# ## Reading errors
# A setting with a wrong value is an error, and all of them are reported at once:
try
  reconstruct(Radon(), "iterative", sinograms; shape = "small", angles, iterations = 1000)
catch err
  showerror(stdout, err)
end

# Keywords that the reconstruction does not have are skipped with a warning, so the same keywords work for several
# reconstructions. The direct reconstruction has no iterations:
settings = (; shape = (32, 32, 32), angles, iterations = 10)
direct, iterative = map(name -> reconstruct(Radon(), name, sinograms; settings...), ("direct", "iterative"))
size(direct) == size(iterative)

# ## Setting what the form does not show
# A form leaves out settings that are rarely needed. They are properties of the plan behind the form, which shows
# everything:
form = RecoForm(Radon(), "iterative"; shape = (32, 32, 32), angles)
RecoPlan(form)

# `reconstruct` takes their names as keywords too. A keyword sets the setting of the form if it has one of that name,
# otherwise all properties of the plan with that name:
image = reconstruct(Radon(), "iterative", sinograms; settings..., solver = FISTASpec)
size(image)

# To set only one of several properties with the same name, name the part of the plan that holds it. Here both calls do the
# same, because only `reco` has a solver. The results differ slightly, because FISTA estimates its step size from a random
# start:
image ≈ reconstruct(Radon(), "iterative", sinograms; settings..., reco = (; solver = FISTASpec))

# [Set Properties](setting.md) describes plans in more detail.

# ## Saving the settings
# A changed form is saved with its values and loaded from the path of its file:
file = joinpath(mktempdir(), "mine.toml")
form.iterations = 5
saveForm(file, form)
RecoForm(Radon(), file).iterations
