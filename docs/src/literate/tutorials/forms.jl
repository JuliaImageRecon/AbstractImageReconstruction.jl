include("../../literate/example/example_include_all.jl") #hide

# # Offer Reconstructions as Forms
# A form gives the users of a package a short list of settings. With its choices, users also exchange whole steps of the
# reconstruction, without knowing the types behind them. This tutorial adds a second preprocessing to the package of the
# previous tutorials and lets the user choose between both.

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

# ## Exchanging a step
# A form belongs to a plan. We start from the plan of the iterative reconstruction. Its step `pre` averages groups of frames:
plan = RecoPlan(Radon(), "iterative")

# Each of the two preprocessings gets a small form: a plan, and an entry for each setting. An entry has a key for scripts, the
# path of the property in this plan, and texts for the user:
groups = RecoForm(plan.pre, [FormEntry(:averages, "numAverages"; label = "Frames per group", limits = (1, 10))];
  help = "Averages groups of frames, which gives fewer images.")
sliding = RecoForm(RecoPlan(SlidingAverageParameters), [
  FormEntry(:width; label = "Width", unit = "frames", limits = (1, 9))];
  help = "Averages each frame with its neighbors.")
nothing #hide

# The whole step `pre` is one entry, and the two forms are its choices. Choosing one puts its plan into the plan of the
# reconstruction:
preprocessing = FormEntry(:preprocessing, "pre"; label = "Averaging", group = "Data",
  help = "Averages reduce noise and blur motion.", choices = ["Groups of frames" => groups, "Sliding" => sliding])
nothing #hide

# ## Adding the other settings
# The iterations belong to a step that is always there. The size of the image and the angles have no default, so the form
# needs them as well:
iterations = FormEntry(:iterations, "reco.iterations"; label = "Iterations", group = "Solver", limits = (1, 100),
  help = "More iterations give a sharper image with more noise.")
shape_entry = FormEntry(:shape, "reco.shape"; label = "Image size", unit = "voxels", group = "Data")
angles_entry = FormEntry(:angles, "reco.angles"; label = "Angles of the views", unit = "rad", group = "Data")
form = RecoForm(plan, [preprocessing, iterations, shape_entry, angles_entry];
  label = "Time series", help = "Iterative reconstruction of several frames.")

# ## Trying the form
# With the other choice, the setting of the sliding average replaces that of the groups:
form.averages = 5
form.preprocessing = "Sliding"
form

# The plan behind the form has another step now, and `build` would give another algorithm:
RecoPlan(form).pre

# The replaced tree keeps its values until it is chosen again:
form.preprocessing = "Groups of frames"
form.averages

# ## Publishing the form
# The file of a form contains its plan and the trees of all choices. The form goes into a folder of the registry, and `addmodule!` allows the types of
# the module in files:
addmodule!(Radon(), SlidingRadon)
folder = mktempdir()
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
