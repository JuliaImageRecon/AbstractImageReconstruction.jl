include("../../literate/example/example_include_data.jl") #hide

# # Build a Reconstruction Package
# The tutorials build a package for Radon data. This one defines its types, a preprocessing step and two direct
# reconstructions. The next ones add an iterative reconstruction, plans and forms.

# The package uses [CTOperators.jl](https://github.com/JuliaImageRecon/CTOperators.jl) for the projections and
# [FFTW.jl](https://github.com/JuliaMath/FFTW.jl) for a filter.

# ## Looking at the data
# The data are five frames of a parallel beam scan with 48 views, and the detector has 48 × 32 cells. They are an array with
# the detector columns, the detector rows, the views and the frames:
size(sinograms)

# They are simulated from a 3D Shepp-Logan phantom with 32 × 32 × 32 voxels, in which one ellipse becomes brighter from frame
# to frame. The figure shows the slice `z = 12` of three frames and its sinograms. In a sinogram, the detector is along the
# horizontal axis and the views along the vertical one.
fig = Figure()
for (i, frame) in enumerate((1, 3, 5))
  plot_image(fig[1, i], images[:, :, 12, frame]; title = "Phantom, frame $frame", colorrange = (0, 1))
  plot_image(fig[2, i], sinograms[:, 12, :, frame]; title = "Sinogram, frame $frame")
end
resize_to_layout!(fig)
fig

#INSERT interface.jl

#INSERT direct.jl

# ## Reconstructing images
# We construct one algorithm per reconstruction. The preprocessing is the same for all, here the first three frames:
pre = RadonPreprocessingParameters(; frames = collect(1:3))
algo_bp = DirectRadonAlgorithm(; pre, reco = RadonBackprojectionParameters(; angles, shape))
algo_ramlak = DirectRadonAlgorithm(; pre, reco = RadonFilteredBackprojectionParameters(; angles, shape))
algo_hann = DirectRadonAlgorithm(; pre, reco = RadonFilteredBackprojectionParameters(; angles, shape, window = :hann))
x_bp, x_ramlak, x_hann = map(algo -> reconstruct(algo, sinograms), (algo_bp, algo_ramlak, algo_hann))
size(x_bp)

# The figure shows the slice `z = 12` of the first frame. The back projection is blurred and has other values. The filter
# removes the blur. With the Hann window the edges are softer.
fig = Figure()
plot_image(fig[1, 1], images[:, :, 12, 1]; title = "Phantom", colorrange = (0, 1))
plot_image(fig[1, 2], x_bp[:, :, 12, 1]; title = "Back projection")
plot_image(fig[2, 1], x_ramlak[:, :, 12, 1]; title = "Filtered, no window", colorrange = (0, 1))
plot_image(fig[2, 2], x_hann[:, :, 12, 1]; title = "Filtered, Hann window", colorrange = (0, 1))
resize_to_layout!(fig)
fig

# The relative errors `‖x - x_true‖ / ‖x_true‖` of the two filtered back projections. The data have no noise, so the smoother
# image has the larger error:
using LinearAlgebra
relerror(x) = norm(x - images[:, :, :, 1:3]) / norm(images[:, :, :, 1:3])
(; ramlak = relerror(x_ramlak), hann = relerror(x_hann))

# A wrong setting is found before anything is computed:
try
  RadonFilteredBackprojectionParameters(; angles, shape, window = :cosine)
catch err
  showerror(stdout, err)
end

# ## Continuing
# Another filter or preprocessing is a new type with a method. The algorithm takes it without a change.
# [Add an Iterative Algorithm](iterative.md) adds an algorithm with other steps.
