include("../../literate/example/example_include_all.jl") #hide

# # Configure Reconstructions with Plans
# A plan describes an algorithm with its settings. It can be incomplete, and its settings can be changed. This tutorial
# uses plans of the package from the previous tutorials, looks for a good number of iterations, and saves the result for the
# users of the package.

# ## Writing a plan
# `RecoPlan` takes the type of an algorithm or of parameters and those settings that are known. The angles and the size of the
# image depend on the scan, so they stay open:
plan = RecoPlan(IterativeRadonAlgorithm;
  pre = RecoPlan(RadonPreprocessingParameters),
  reco = RecoPlan(IterativeRadonReconstructionParameters; solver = CGNRSpec, iterations = 20,
    penalties = [L2(0.001)], constraints = [PositiveProjection()]))

# ## Setting properties
# Properties are set by their place in the tree. `setAll!` finds them by their name instead, wherever they are:
plan.pre.frames = [1]
setAll!(plan; angles, shape)
plan.reco.shape

# `build` checks the settings and constructs the algorithm:
x = reconstruct(build(plan), sinograms)
size(x)

# If something is missing or wrong, it reports all errors with their places:
broken = copy(plan)
broken.pre.numAverages = 0
clear!(broken.reco)
try
  build(broken)
catch err
  showerror(stdout, err)
end

# ## Comparing settings
# [`@plan_sweep`](@ref) gives one plan per value of a setting. We add noise to the data and reconstruct with different
# numbers of iterations:
using LinearAlgebra, Random
noisy = sinograms .+ 0.5f0 .* randn(MersenneTwister(1), Float32, size(sinograms))
iterations = [1, 2, 3, 5, 7, 10, 15, 20, 30, 50]
results = [reconstruct(build(p), noisy) for p in @plan_sweep(plan.reco.iterations = iterations)]
relerror(x) = norm(x - images[:, :, :, 1:1]) / norm(images[:, :, :, 1:1])
errors = relerror.(results)
best = iterations[argmin(errors)]

# The figure shows the relative error `‖x - x_true‖ / ‖x_true‖` over the iterations. The first iterations reconstruct the
# image, the later ones also the noise.
fig = Figure(size = (500, 300))
ax = CairoMakie.Axis(fig[1, 1]; xlabel = "Iterations", ylabel = "Relative error")
scatterlines!(ax, iterations, errors)
fig

# The slice `z = 12` of the first frame for the smallest, the best and the largest number of iterations:
fig = Figure()
for (i, n) in enumerate((1, best, 50))
  plot_image(fig[1, i], results[findfirst(==(n), iterations)][:, :, 12, 1]; title = "Iterations: $n", colorrange = (0, 1))
end
resize_to_layout!(fig)
fig

# ## Saving a plan for others
# We keep the number of iterations and remove what belongs to this scan:
plan.reco.iterations = best
setAll!(plan; angles = missing, shape = missing, frames = missing)
folder = mktempdir()
savePlan(joinpath(folder, "noisy.toml"), plan)
print(read(joinpath(folder, "noisy.toml"), String))

# A package has such files in the folder of its registry. Here we add ours to the registry:
addplans!(Radon(), folder)
RecoPlans(Radon())

# The plan is then used by its name. The keywords set the open properties:
x = reconstruct(Radon(), "noisy", noisy; angles, shape)
size(x)

# ## Continuing
# The user of this plan still has to know the names in the code, and which values are sensible.
# [Offer Reconstructions as Forms](forms.md) adds this information.
