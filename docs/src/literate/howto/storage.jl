include("../../literate/example/example_include_all.jl") #hide

# # Plan Storage and Usability

# When working with serialized `RecoPlan`s, managing modules and plan files becomes important.
# This guide shows how to set up a plan storage system for automatic RecoPlan and module discovery.
# Ideally, this is implemented in a reconstruction package and abstracted away from the users.

# ## Setting up a basic storage system

# Here's a simple system for managing plan directories and modules.
# We first track plans and modules for our reconstruction:
const recoPlanPaths = AbstractString[]
const recoPlanModules = Module[@__MODULE__, AbstractImageReconstruction, OurRadonReco, RegularizedLeastSquares]

# Then we define methods to extend our storage:
addRecoPlanPath(path) = !(path in recoPlanPaths) ? pushfirst!(recoPlanPaths, path) : nothing
addRecoPlanModule(mod) = !(mod in recoPlanModules) ? push!(recoPlanModules, mod) : nothing
getRecoPlanModules() = recoPlanModules

function getRadonPlanList(; full = false)
  result = String[]
  for path in recoPlanPaths
    if isdir(path)
      plans = filter(a -> contains(a, ".toml"), readdir(path, join = full))
      push!(result, plans...)
    end
  end
  return result
end

# We then define a helper function that lets us find a plan if a user provides the name:
function planpath(name::AbstractString)
  for dir in recoPlanPaths
    filename = joinpath(dir, "$(name).toml")
    isfile(filename) && return filename
  end
  isfile(name) && return name
  throw(ArgumentError("Could not find plan: $name"))
end

# ## Storing Radon plans

# Once we define this tooling in our Radon package, we can provide default reconstruction algorithms.
# Let's assume we have a subfolder called `config` for stored `RecoPlan`s:

const DEFAULT_PLANS_PATH = joinpath(@__DIR__, "config")
if !isdir(DEFAULT_PLANS_PATH)
  mkdir(DEFAULT_PLANS_PATH)
end

# We can add this path when loading our Radon package:
addRecoPlanPath(DEFAULT_PLANS_PATH)

# Then we define helper functions that either load a plan directly from a file or search for a stored one:

function loadRadonPlan(planfile::AbstractString, modules; kwargs...)
  return open(planfile, "r") do io
    return loadRadonPlan(io, modules; kwargs...)
  end
end

function loadRadonPlan(io, modules; kwargs...)
  plan = loadPlan(io, modules)
  setAll!(plan; kwargs...)
  return plan
end

function RadonRecoPlan(value::String, modules = getRecoPlanModules(); kwargs...)
  if isfile(value) && endswith(value, ".toml")
    return loadRadonPlan(value, modules; kwargs...)
  else
    return loadRadonPlan(planpath(value), modules; kwargs...)
  end
end

# We can also provide a helper reconstruction function:
function AbstractImageReconstruction.reconstruct(name::String, sino; modules = getRecoPlanModules(), kwargs...)
  plan = RadonRecoPlan(name, modules; kwargs...)
  return reconstruct(build(plan), sino)
end

# Let's now populate our storage with some reconstructions.
# First, a simple direct reconstruction:
plan = RecoPlan(DirectRadonAlgorithm;
  pre = RecoPlan(RadonPreprocessingParameters),
  reco = RecoPlan(RadonBackprojectionParameters)
)
savePlan(joinpath(DEFAULT_PLANS_PATH, "direct.toml"), plan)

# Then, a filtered back projection:
plan = RecoPlan(DirectRadonAlgorithm;
  pre = RecoPlan(RadonPreprocessingParameters),
  reco = RecoPlan(RadonFilteredBackprojectionParameters)
)
savePlan(joinpath(DEFAULT_PLANS_PATH, "filtered.toml"), plan)

# Lastly, an iterative reconstruction:
plan = RecoPlan(IterativeRadonAlgorithm;
  pre = RecoPlan(RadonPreprocessingParameters),
  reco = RecoPlan(IterativeRadonReconstructionParameters)
)
savePlan(joinpath(DEFAULT_PLANS_PATH, "iterative.toml"), plan)

# ## Using stored plans

# With this system, using our reconstructions becomes much simpler.
# Users only need to load our reconstruction package `OurRadonReco`:

# ```julia
# using OurRadonReco
# ```

# Then they can list available plans:
getRadonPlanList()

# Load a plan by name (modules are automatically used):
plan = RadonRecoPlan("filtered")

# Or set up reconstructions using the plans directly or our helper method. Each keyword must name a property of the
# plan:
params = Dict{Symbol, Any}()
params[:frames] = collect(1:3)
params[:shape] = size(images)[1:3]
params[:angles] = angles
image_direct = reconstruct("direct", sinograms; params...)
image_filtered = reconstruct("filtered", sinograms; params...)
image_iter = reconstruct("iterative", sinograms; params..., eltype = eltype(sinograms), iterations = 20,
  reg = [L2Regularization(0.001), PositiveRegularization()], solver = CGNR)

# The figure shows the first three frames at slice `z = 12`, one row per frame: the phantom, the sinogram and the
# reconstructions of the three stored plans.
fig = Figure()
for i = 1:3
  plot_image(fig[i,1], images[:, :, 12, i], title = i == 1 ? "Phantom" : "")
  plot_image(fig[i,2], sinograms[:, 12, :, i], title = i == 1 ? "Sinogram" : "")
  plot_image(fig[i,3], image_direct[:, :, 12, i], title = i == 1 ? "BP" : "")
  plot_image(fig[i,4], image_filtered[:, :, 12, i], title = i == 1 ? "Filtered BP" : "")
  plot_image(fig[i,5], image_iter[:, :, 12, i], title = i == 1 ? "Iterative" : "")
end
resize_to_layout!(fig)
fig

# If users want to extend our package with new algorithms, they can write new parameters or algorithms and add them to our tracking setup.
# Similarly, other packages built on ours can add themselves during loading and make their plans available through our base interface.
# We could also define package extensions which trigger on GPU packages being loaded and add GPU-specific parameters and/or track the GPU modules.

# Some further steps to flesh out such a system:
# - Keyword arguments can change plan structures and should be applied in a specific order
# - Graphical interface to allow users full control over nested algorithms
# - The `reconstruct` helper function commits type piracy since neither `String`s, `Array`s, nor the function itself are defined in `OurRadonReco`