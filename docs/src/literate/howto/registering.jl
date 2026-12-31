include("../../literate/example/example_include_all.jl") #hide

# # Register Plans and Forms
# A reconstruction package provides ready plans for its algorithms, and users load them by name. The plans and the
# modules whose types they contain are kept in the registry of the package's modality.

# ## Defining the modality and its registry
# The example package defines its modality `Radon`, a registry with a folder of plan files and its modules, and the
# trait that gives its algorithms the modality (see the interface of the example):
# ```julia
# struct Radon <: AbstractModality end
# const PLANS = PlanRegistry(paths = [joinpath(@__DIR__, "..", "plans")],
#   modules = [OurRadonReco, TomographicProblems])
# AbstractImageReconstruction.registry(::Radon) = PLANS
# AbstractImageReconstruction.modality(::Type{<:AbstractRadonAlgorithm}) = Radon()
# ```
# The registry is a constant of the package, so that it is part of the precompiled package. Its modules are those of
# the package and of the packages whose types the plans contain, here TomographicProblems for the solvers, penalties
# and constraints. Types are looked up in these modules and their submodules, exported or not, and the types of
# Julia's `Base` are always available. Functions, for links and as values, come from the registered modules only,
# because loading a plan calls the functions of its links; `addmodule!(Radon(), Base)` would let files call any
# function of `Base`. The name of the modality is written to the files; `modalityname` changes it.

# ## Listing and loading plans
# `RecoPlans` lists the plans of the registry, the file names without `.toml`. A plan file can also hold a form, see
# [Define a Form](forms.md), and `RecoForms` lists only these files:
RecoPlans(Radon())

# `RecoPlan(Radon(), name; kwargs...)` loads a plan by its name, or from a path to a file, and sets the keywords with
# the rules of `setAll!`:
plan = RecoPlan(Radon(), "iterative"; frames = collect(1:3), shape = size(images)[1:3], angles)

# The plan file holds the solver, the number of iterations and the penalties; the data determine the
# shape and the angles:
savePlan(stdout, RecoPlan(Radon(), "iterative"), Radon())

# ## Reconstructing by name
# `reconstruct(Radon(), name, data; kwargs...)` loads the plan, sets the keywords, builds the algorithm and
# reconstructs:
params = (; frames = collect(1:3), shape = size(images)[1:3], angles)
image_direct = reconstruct(Radon(), "direct", sinograms; params...)
image_iter = reconstruct(Radon(), "iterative", sinograms; params...)
nothing #hide

# The figure shows the first three frames at slice `z = 12`: the phantom, the sinogram and the reconstructions of the
# two plans.
fig = Figure()
for i = 1:3
  plot_image(fig[i,1], images[:, :, 12, i], title = i == 1 ? "Phantom" : "")
  plot_image(fig[i,2], sinograms[:, 12, :, i], title = i == 1 ? "Sinogram" : "")
  plot_image(fig[i,3], image_direct[:, :, 12, i], title = i == 1 ? "Filtered BP" : "")
  plot_image(fig[i,4], image_iter[:, :, 12, i], title = i == 1 ? "Iterative" : "")
end
resize_to_layout!(fig)
fig

# The registry keeps the plan as loaded, together with its plan store, by the file and its modification time. Each call works on a copy of the kept plan, which shares the store: results of `:shared` caches
# (see [Cache Results](caching.md)) are reused by the next calls, while the keywords of one call do not carry over to the
# next. A changed file is loaded again. Results are kept within the `maxsize` of each cache, so calls whose keywords
# alternate between values that enter a cache key compute again. To keep more results, load the plan with `RecoPlan` and
# use `cachesize!` on it.
image_iter = reconstruct(Radon(), "iterative", sinograms; params...,
  iterations = 5)
nothing #hide
#-
RecoPlan(Radon(), "iterative").reco.iterations

# The results stay in memory, also that of a GPU, as long as the plan is kept. The registry keeps the 3 most recently used
# plans. `cachesize!` changes this number, the keyword `maxplans` of `PlanRegistry` sets it for a new registry, and
# `emptycaches!` removes the kept plans with their results. A single call with `cache = false` does not use or keep a plan:
cachesize!(Radon(), 1)
emptycaches!(Radon())
image_iter = reconstruct(Radon(), "iterative", sinograms; cache = false, params..., iterations = 5)
cachesize!(Radon(), 3)
nothing #hide

# ## Adding plans and modules
# Other packages, and users, add folders of plans and modules to a registry, also of a modality they do not own. A
# folder added with `addplans!` is searched first, so its plans hide those of the same name:
dir = mktempdir()
plan = RecoPlan(Radon(), "iterative"; iterations = 3)
savePlan(joinpath(dir, "fast.toml"), plan, Radon())
addplans!(Radon(), dir)
RecoPlans(Radon())

# `addmodule!` adds a module whose types plans may contain. A package calls both in its `__init__`, because the
# registry is a constant of the package that owns the modality and changes to it are not precompiled with another
# package. The package that owns the modality adds its own plan folder in `__init__` as well if the package may move
# after precompilation, for example into a system image or an app: the paths given to `PlanRegistry` become absolute
# when the constant is created, at precompile time.
# ```julia
# function __init__()
#   addplans!(Radon(), joinpath(@__DIR__, "..", "plans"))
#   addmodule!(Radon(), @__MODULE__)
# end
# ```
# Here we add a parameter of this page:
@parameter struct MedianPreprocessingParameters <: AbstractRadonPreprocessingParameters
  frames::Vector{Int64} = Int64[]
end
addmodule!(Radon(), @__MODULE__)

# ## Listing options
# `options(plan, path)` returns the types of parameters and algorithms of the registered modules that fit a property,
# for example for a graphical interface. The modality comes from the root algorithm of the plan:
plan = RecoPlan(Radon(), "direct")
options(plan, "reco")
#-
options(plan, "pre")

# ## Testing the plans of a package
# `testplans` loads every plan of the registry, saves it, loads it again and compares the saved files. It returns
# `true` or throws an error naming the plan, for the tests of a package:
testplans(Radon())
