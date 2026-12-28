# # Getting Started
# This page writes a small reconstruction package with one algorithm, reconstructs an image with it, and changes and saves
# its settings.

# ## Simulating data
# We use a slice of the Shepp-Logan phantom with 64 × 64 pixels and a parallel beam with 60 views from
# [CTOperators.jl](https://github.com/JuliaImageRecon/CTOperators.jl). The projector `op` computes the integrals of the image
# along the rays. Some noise is added to them:
using CTOperators, ImagePhantoms, CairoMakie, Random
using Tomograms: axiscoords
grid = GridGeometry((64, 64); center = (0, 0))
x_true = Float32.(phantom(axiscoords(grid, 1), axiscoords(grid, 2), shepp_logan(SheppLoganToft(); fovs = (64, 64)), 2))

geometry = parallel_beam(; angles = range(0, π, 61)[1:60], nu = 96, nv = 1, du = 1.0)
op = JosephProjector(grid, geometry)
y = op * x_true
y .+= 0.2f0 .* randn(MersenneTwister(1), Float32, size(y))
size(y)

# ## Writing the package
# The package has one step and an algorithm that runs it. The step is a struct with settings, defined with
# [`@parameter`](@ref), and a method that computes. It solves the reconstruction with SIRT, a simple iterative method:
# project the image, compare the result with the data, and project the weighted difference back.
module TinyReco
using AbstractImageReconstruction, CTOperators

@parameter struct SIRTParameters <: AbstractImageReconstructionParameters
  "Number of pixels"
  shape::NTuple{2, Int}
  "Number of updates of the image"
  iterations::Int = 50

  @validate begin
    @assert iterations > 0 "iterations must be positive"
  end
end

function (params::SIRTParameters)(::Type{<:AbstractImageReconstructionAlgorithm}, y, geometry)
  op = JosephProjector(GridGeometry(params.shape; center = (0, 0)), geometry)
  x = zeros(eltype(y), params.shape)
  rows = max.(op * one.(x), 1)
  columns = max.(adjoint(op) * one.(y), 1)
  for _ in 1:params.iterations
    x .+= (adjoint(op) * ((y .- op * x) ./ rows)) ./ columns
    x .= max.(x, 0)
  end
  return x
end

@reconstruction struct SIRT <: AbstractImageReconstructionAlgorithm
  reco::SIRTParameters
end
AbstractImageReconstruction.perform(algo::SIRT, y, geometry) = algo.reco(SIRT, y, geometry)

struct Tiny <: AbstractModality end
const PLANS = PlanRegistry(modules = [TinyReco])
AbstractImageReconstruction.registry(::Tiny) = PLANS
AbstractImageReconstruction.modality(::Type{SIRT}) = Tiny()
end
nothing #hide

# The method [`perform`](@ref AbstractImageReconstruction.perform) defines what the algorithm does. The last four lines are
# only needed to save settings: `Tiny` stands for the package, and its registry names the module with the types.

# ## Reconstructing an image
# The algorithm is constructed with its settings, and `reconstruct` runs it with the data:
using AbstractImageReconstruction
algo = TinyReco.SIRT(; reco = TinyReco.SIRTParameters(; shape = (64, 64)))
x = reconstruct(algo, y, geometry)
size(x)

# The figure shows the phantom, the data and the reconstruction. In the data, the detector is along the horizontal axis and
# the views along the vertical one.
function show_images!(fig, images...)
  for (i, (title, image)) in enumerate(images)
    ax = CairoMakie.Axis(fig[1, 2i - 1]; title, yreversed = true, width = 170, height = 170)
    hidedecorations!(ax)
    Colorbar(fig[1, 2i], heatmap!(ax, image; colorrange = title == "Data" ? extrema(image) : (0, 1)))
  end
  resize_to_layout!(fig)
  return fig
end
show_images!(Figure(), "Phantom" => x_true, "Data" => y[:, 1, :], "Reconstruction" => x)

# ## Changing the settings
# The settings of an algorithm are fixed. A plan holds the same settings, and they can be changed. [`build`](@ref) makes an
# algorithm from it:
plan = toPlan(algo)
plan.reco.iterations = 5
x_5 = reconstruct(build(plan), y, geometry)
nothing #hide

# With 5 iterations the image is still blurred:
show_images!(Figure(), "5 iterations" => x_5, "50 iterations" => x)

# ## Saving the settings
# A plan is saved as a TOML file:
file = joinpath(mktempdir(), "sirt.toml")
savePlan(file, plan)
print(read(file, String))

# The file can be loaded again, here with another number of iterations:
plan = RecoPlan(TinyReco.Tiny(), file; iterations = 20)
size(reconstruct(build(plan), y, geometry))

# ## Continuing
# [Build a Reconstruction Package](direct.md) starts a larger package with several steps that can be exchanged.
# [Reconstruct by Name](../howto/by_name.md) shows how a finished package is used.
