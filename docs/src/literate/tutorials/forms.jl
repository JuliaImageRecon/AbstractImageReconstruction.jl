include("../../literate/example/example_include_all.jl") #hide

# # Offer Reconstructions as Forms
# A form gives the users of a package a short list of settings with texts, limits and choices. This tutorial adds a second
# preprocessing to the package of the previous tutorials and lets the user choose between both.

# ## Adding a preprocessing
# The preprocessing of the package averages groups of frames, which gives fewer images. The alternative is a sliding average:
# each frame is averaged with its neighbors, so the number of images stays the same. It has a setting of its own, the width.
# It could be part of the package, or of another one like here:
module SlidingRadon
using AbstractImageReconstruction, Statistics
using ..OurRadonReco: AbstractRadonAlgorithm, AbstractRadonPreprocessingParameters

@parameter struct SlidingAverageParameters <: AbstractRadonPreprocessingParameters
  "Number of frames in each average"
  width::Int = 3

  @validate begin
    @assert isodd(width) && width > 0 "width must be odd and positive"
  end
end
function (params::SlidingAverageParameters)(::Type{<:AbstractRadonAlgorithm}, data::AbstractArray{T, 4}) where {T}
  half, n = params.width ÷ 2, size(data, 4)
  return stack(i -> dropdims(mean(data[:, :, :, max(1, i - half):min(n, i + half)]; dims = 4); dims = 4), 1:n)
end
end
using .SlidingRadon: SlidingAverageParameters

# ## Choosing the settings
# A form belongs to a plan. We start from the plan of the iterative reconstruction:
plan = RecoPlan(Radon(), "iterative")

# Each entry of the form has a key for scripts, the path of a property, and texts for the user. We begin with two simple
# settings:
iterations = FormEntry(:iterations, "reco.iterations"; label = "Iterations", group = "Solver", limits = (1, 100),
  help = "More iterations give a sharper image with more noise.")
regularization = FormEntry(:regularization, "reco.penalties"; label = "Regularization", group = "Solver",
  choices = ["Weak" => [L2(0.001)], "Strong" => [L2(0.1)]])
nothing #hide

# The preprocessing is a choice between two parts of the plan. The settings of both are entries too. They have different
# paths, and only those of the chosen part can be set:
preprocessing = FormEntry(:preprocessing, "pre"; label = "Averaging", group = "Data",
  help = "Averages reduce noise and blur motion.",
  choices = ["Groups of frames" => plan.pre, "Sliding" => SlidingAverageParameters()])
averages = FormEntry(:averages, "pre.numAverages"; label = "Frames per group", group = "Data", limits = (1, 10))
width = FormEntry(:width, "pre.width"; label = "Width", unit = "frames", group = "Data", limits = (1, 9))
nothing #hide

# The size of the image and the angles have no default, so the form needs them as well:
shape_entry = FormEntry(:shape, "reco.shape"; label = "Image size", unit = "voxels", group = "Data")
angles_entry = FormEntry(:angles, "reco.angles"; label = "Angles of the views", unit = "rad", group = "Data")
form = RecoForm(plan, [iterations, regularization, preprocessing, averages, width, shape_entry, angles_entry];
  label = "Time series", help = "Iterative reconstruction of several frames.")

# ## Trying the form
# After another choice, its settings appear. The other part keeps its values until it is chosen again:
form.averages = 5
form.preprocessing = "Sliding"
form

# ## Publishing the form
# The file of a form contains its plan. The form goes into a folder of the registry, and `addmodule!` allows the types of
# the module in files:
addmodule!(Radon(), SlidingRadon)
folder = mktempdir()
form.preprocessing = "Groups of frames"
form.averages = 1
saveForm(joinpath(folder, "timeseries.toml"), form)
addplans!(Radon(), folder)
RecoForms(Radon())

# A package has the file in its own folder, and [`testplans`](@ref) tests all files of the registry:
testplans(Radon())

# ## Reconstructing with the form
# Users of the package reconstruct by the name of the form. We compare both averages for data with noise. Choices are set
# before the settings they bring, so the order of the keywords does not matter:
using Random
noisy = sinograms .+ 0.5f0 .* randn(MersenneTwister(1), Float32, size(sinograms))
settings = (; shape, angles, iterations = 10)
x_single = reconstruct(Radon(), "timeseries", noisy; settings...)
x_groups = reconstruct(Radon(), "timeseries", noisy; settings..., averages = 5)
x_sliding = reconstruct(Radon(), "timeseries", noisy; settings..., width = 3, preprocessing = "Sliding")
size(x_single, 4), size(x_groups, 4), size(x_sliding, 4)

# The figure shows the slice `z = 12`: the third frame without averages, the average of all five frames, and the third frame
# of the sliding average.
fig = Figure()
plot_image(fig[1, 1], x_single[:, :, 12, 3]; title = "Single frame", colorrange = (0, 1))
plot_image(fig[1, 2], x_groups[:, :, 12, 1]; title = "Average of all frames", colorrange = (0, 1))
plot_image(fig[1, 3], x_sliding[:, :, 12, 3]; title = "Sliding average", colorrange = (0, 1))
resize_to_layout!(fig)
fig

# ## Continuing
# [Define a Form](../howto/forms.md) describes the entries and their keys in more detail.
# [Show a Form in a Frontend](../howto/frontend.md) shows how a graphical interface uses the form.
