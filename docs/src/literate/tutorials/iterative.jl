include("../../literate/example/example_include_data.jl") #hide
include("../../literate/example/interface.jl") #hide
include("../../literate/example/direct.jl") #hide

# # Add an Iterative Algorithm
# An iterative reconstruction searches for the image whose projections fit the data best. This tutorial adds one to the
# package of [Build a Reconstruction Package](direct.md). It reuses the preprocessing and the projector.

#INSERT iterative.jl

# ## Reconstructing images
# We reconstruct three frames with 20 iterations of the solver CGNR, a weak L2 penalty and no negative values. The filtered
# back projection serves as a comparison:
pre = RadonPreprocessingParameters(; frames = collect(1:3))
reco = IterativeRadonReconstructionParameters(; shape, angles, iterations = 20, solver = CGNRSpec,
  penalties = [L2(0.001)], constraints = [PositiveProjection()])
x_iterative = reconstruct(IterativeRadonAlgorithm(; pre, reco), sinograms)
x_filtered = reconstruct(DirectRadonAlgorithm(; pre, reco = RadonFilteredBackprojectionParameters(; angles, shape)), sinograms)
size(x_iterative)

# The figure shows the slice `z = 12` of the first frame. The iterative reconstruction has sharper edges and no negative
# values outside of the head.
fig = Figure()
plot_image(fig[1, 1], images[:, :, 12, 1]; title = "Phantom", colorrange = (0, 1))
plot_image(fig[1, 2], x_filtered[:, :, 12, 1]; title = "Filtered back projection", colorrange = (0, 1))
plot_image(fig[1, 3], x_iterative[:, :, 12, 1]; title = "Iterative", colorrange = (0, 1))
resize_to_layout!(fig)
fig

# The relative errors `‖x - x_true‖ / ‖x_true‖` over the three frames:
using LinearAlgebra
relerror(x) = norm(x - images[:, :, :, 1:3]) / norm(images[:, :, :, 1:3])
(; filtered = relerror(x_filtered), iterative = relerror(x_iterative))

# ## Continuing
# Every other setting needs another algorithm, with all its parameters.
# [Configure Reconstructions with Plans](plans.md) makes this easier.
