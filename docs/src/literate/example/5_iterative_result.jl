include("../../literate/example/example_include_all.jl") #hide

# # Iterative Reconstruction Result
# We can now use the iterative algorithms to reconstruct the first three images of our time series.
# We first prepare our parameters. For this example we will use the Conjugate Gradient Normal Residual solver with 20 iterations and a L2 regularization of 0.001. Furthermore, we will project the final result to positive values:
pre = RadonPreprocessingParameters(frames = collect(1:3))
iter_reco = IterativeRadonReconstructionParameters(; eltype = eltype(sinograms), shape = size(images)[1:3], angles = angles, iterations = 20, reg = [L2Regularization(0.001), PositiveRegularization()], solver = CGNR);

# Again we can construct the algorithm with our parameters:
algo_iter = IterativeRadonAlgorithm(; pre, reco = iter_reco);

# And apply it to our sinograms:
imag_iter = reconstruct(algo_iter, sinograms);

# The relative error `‖x - x_true‖ / ‖x_true‖` of the reconstruction to the phantoms of the three frames:
using LinearAlgebra
norm(imag_iter - images[:, :, :, 1:3]) / norm(images[:, :, :, 1:3])

# The error is lower than that of the filtered back projections on the previous page.

# Each row of the figure shows one frame at slice `z = 12`: the phantom, the sinogram and the iterative reconstruction,
# whose edges are sharper than those of the filtered back projections.
fig = Figure()
for i = 1:3
  plot_image(fig[i,1], images[:, :, 12, i], title = i == 1 ? "Phantom" : "")
  plot_image(fig[i,2], sinograms[:, 12, :, i], title = i == 1 ? "Sinogram" : "")
  plot_image(fig[i,3], imag_iter[:, :, 12, i], title = i == 1 ? "CGNR" : "")
end
resize_to_layout!(fig)
fig

# As was already mentioned for the direct reconstruction, the iterative algorithm also needs to be constructed again for any parameter change. This can already be quite tedious with the number of parameters we have here.
# To make this process easier, we can use the `RecoPlan` feature of `AbstractImageReconstruction`. This allows us to define a plan for the reconstruction, which can then be used to easily reconstruct the images.

# ## Using a RecoPlan
# A `RecoPlan` is a thin wrapper around nested key-value pairs that represent the same tree structure of our algorithm and parameters. The plan can be fully parameterized and then used to create the algorithm.
# But it can also miss parameters and describe the structure of the algorithm only. This can be useful to create a template for the reconstruction, which can be filled with parameters later on.

# We can create a plan from our algorithm:
plan = toPlan(algo_iter)

# The parameters of our plan can be accessed/traversed the same way as the algorithm:
plan.pre.frames == algo_iter.pre.frames

# And each nested algorithm and parameter struct was converted to a plan:
typeof(plan.pre)

# Unlike the algorithm, we can easily change the parameters of the plan:
plan.reco.iterations = 30
plan.pre.frames = collect(1:5)

# Instead of traversing the properties of the plan/algorithm, we can also use the `setAll!` function to set all properties of the same name in the plan at once:
setAll!(plan, :solver, FISTA);
# This also works with dictionaries of symbols and values:
dict = Dict{Symbol, Any}(:reg => [L1Regularization(0.001)])
setAll!(plan, dict);

# Once we have parameterized our plan, we can build the algorithm from it:
algo_iter = build(plan)
imag_iter = reconstruct(algo_iter, sinograms)

# The figure shows all five frames at slice `z = 12`, reconstructed with FISTA and an L1 regularization: the phantom,
# the sinogram and the reconstruction.
fig = Figure()
for i = 1:5
  plot_image(fig[i,1], images[:, :, 12, i], title = i == 1 ? "Phantom" : "")
  plot_image(fig[i,2], sinograms[:, 12, :, i], title = i == 1 ? "Sinogram" : "")
  plot_image(fig[i,3], imag_iter[:, :, 12, i], title = i == 1 ? "FISTA" : "")
end
resize_to_layout!(fig)
fig

# It's also possible to clear the plan and remove all set parameters. By default this preserves the structure of the plan. Such a plan can be used as a template for further reconstructions and stored as a TOML file:
clear!(plan)
savePlan(stdout, plan) # to save to file use `savePlan("path/to/file.toml", plan)`

# Note that the serialization here is not the same as storing the binary representation of the algorithm or the RecoPlan.
# We essentially store key-value pairs which can be used in keyword-argument constructors to recreate the algorithm, however depending on the version of our Reco package, the underlying structs might change.
# It is also possible to define custom serialization and deserialization functions for a plan's parameters.

# For more information on `RecoPlan`, see the how-to guides in the documentation. 