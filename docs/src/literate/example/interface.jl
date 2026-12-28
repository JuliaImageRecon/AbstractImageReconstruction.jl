# ## Defining the types of the package
# A package starts with abstract types of its own for algorithms and parameters. Methods for them do not affect other
# packages:
using AbstractImageReconstruction
export AbstractRadonAlgorithm, AbstractRadonParameters, AbstractRadonPreprocessingParameters, AbstractRadonReconstructionParameters, AbstractDirectRadonAlgorithm, AbstractIterativeRadonAlgorithm, RadonPreprocessingParameters, radonoperator, framecount, Radon #hide
abstract type AbstractRadonAlgorithm <: AbstractImageReconstructionAlgorithm end
abstract type AbstractRadonParameters <: AbstractImageReconstructionParameters end
nothing #hide

# Direct and iterative algorithms have different steps, so each kind has a type:
abstract type AbstractDirectRadonAlgorithm <: AbstractRadonAlgorithm end
abstract type AbstractIterativeRadonAlgorithm <: AbstractRadonAlgorithm end
nothing #hide

# The parameters are divided into those for the preprocessing and those for the reconstruction:
abstract type AbstractRadonPreprocessingParameters <: AbstractRadonParameters end
abstract type AbstractRadonReconstructionParameters <: AbstractRadonParameters end
nothing #hide

# ## Writing the preprocessing
# The first step selects frames and averages them. The macro [`@parameter`](@ref) defines a struct with a keyword
# constructor. The strings document the fields, and the checks in `@validate` run in the constructor:
using Statistics
@parameter struct RadonPreprocessingParameters <: AbstractRadonPreprocessingParameters
  "Frames to reconstruct, all frames if empty"
  frames::Vector{Int64} = []
  "Number of consecutive frames averaged into one"
  numAverages::Int64 = 1

  @validate begin
    @assert numAverages >= 1 "numAverages must be at least 1"
  end
end
nothing #hide

# The computation of a step is a method of its parameters. The first argument is the type of the algorithm that calls the
# step. With an abstract type here, the step works in all algorithms of the package:
function (params::RadonPreprocessingParameters)(::Type{<:AbstractRadonAlgorithm}, data::AbstractArray{T, 4}) where {T}
  frames = isempty(params.frames) ? (1:size(data, 4)) : params.frames
  data = data[:, :, :, frames]

  if params.numAverages > 1
    data = reshape(data, size(data)[1:3]..., params.numAverages, :)
    data = dropdims(mean(data, dims = 4), dims = 4)
  end

  return data
end
framecount(frames) = length(frames) #hide
nothing #hide

# ## Projecting images
# All reconstructions need the projector of CTOperators for an image with the given number of voxels. The voxels and the
# detector cells have the size 1, and the detector has one row per slice:
using CTOperators
function radonoperator(shape::NTuple{3, Int}, angles, nu::Int)
  image = GridGeometry(shape; center = (0, 0, 0))
  geometry = parallel_beam(; angles, nu, nv = shape[3], du = 1.0, dv = 1.0)
  return JosephProjector(image, geometry)
end
nothing #hide

# ## Defining the modality
# The modality is a type that stands for the package in saving, loading and finding plans. Its registry holds the folders
# with the plan files and the modules whose types a file may contain, here also those of
# [TomographicProblems.jl](https://github.com/JuliaImageRecon/TomographicProblems.jl) for the next tutorial:
using TomographicProblems
struct Radon <: AbstractModality end
const PLANS = PlanRegistry(paths = [joinpath(@__DIR__, "..", "..", "plans")],
  modules = [@__MODULE__, TomographicProblems])
AbstractImageReconstruction.registry(::Radon) = PLANS
AbstractImageReconstruction.modality(::Type{<:AbstractRadonAlgorithm}) = Radon()
nothing #hide
