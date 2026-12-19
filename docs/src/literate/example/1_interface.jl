# # Interface
# This section introduces the abstract types we need to implement for our reconstruction package and how they relate to interface and types of AbstractImageReconstruction.jl.

# ## Defining abstract types
# We start by defining the abstract types we need to implement for our reconstruction package. AbstractImageReconstruction.jl provides two abstract types:
# ```julia
# abstract type AbstractImageReconstructionAlgorithm end
# abstract type AbstractImageReconstructionParameters end
# ```
# `AbstractImageReconstructionAlgorithms` represent a given reconstruction algorithm, while `AbstractImageReconstructionParameters` represent the steps and settings of an algorithm.
# An algorithm is a struct whose fields are its steps and settings. Once constructed, algorithms can be used to reconstruct images repeatedly.

# For our package we extend these abstract types with our own abstract subtypes:
using AbstractImageReconstruction
export AbstractRadonAlgorithm, AbstractRadonParameters, AbstractRadonPreprocessingParameters, AbstractRadonReconstructionParameters, AbstractDirectRadonAlgorithm, AbstractIterativeRadonAlgorithm, RadonPreprocessingParameters, radonoperator, framecount, Radon # hide
abstract type AbstractRadonAlgorithm <: AbstractImageReconstructionAlgorithm end
abstract type AbstractRadonParameters <: AbstractImageReconstructionParameters end

# Later on we will have parameters that are shared between different algorithms and parameters for different processing steps of a reconstruction.
# In our case we will have preprocessing parameters and reconstruction parameters. For these we introduce the following abstract types:
abstract type AbstractRadonPreprocessingParameters <: AbstractRadonParameters end
abstract type AbstractRadonReconstructionParameters <: AbstractRadonParameters end

# Since we want to implement both direct and iterative methods for our reconstruction, we introduce the following abstract types:
abstract type AbstractDirectRadonAlgorithm <: AbstractRadonAlgorithm end
abstract type AbstractIterativeRadonAlgorithm <: AbstractRadonAlgorithm end

# ## Implementing steps and algorithms
# In AbstractImageReconstruction.jl, reconstruction algorithms are composed of *parameters*. Parameters are callable objects that implement individual processing steps.
# An algorithm calls its steps with its own type, without type parameters. A parameter type `MyParams` is expected to implement one of:
# ```julia
#   (param::MyParams)(::Type{<:MyAlgorithm}, inputs...)
#   (param::MyParams)(algo::MyAlgorithm,      inputs...)
# ```
# The type-based variant is preferred: such a step depends only on its inputs and can be reused by other algorithms. The default implementation of
# ```julia
#   (param::AbstractImageReconstructionParameters)(algo::AbstractImageReconstructionAlgorithm, inputs...) = param(algorithmtype(algo), inputs...)
# ```
# forwards a call with an algorithm instance to the type-based method.

# An algorithm implements the method `AbstractImageReconstruction.perform(algo, inputs...)`, which passes the inputs through its steps.
# There is no requirement to implement a strict linear pipeline.

# To extend an existing algorithm with new behavior, it's enough to implement new parameters or potentially add an algorithm.
# Later on, we will see more infrastructure of the package which focuses on parameters and their configuration.

# Let's define a preprocessing step that we can share between our algorithms. We want to
# allow the user to select certain frames from a time series and average them. We will use
# the `@parameter` macro. This is similar to `Base.@kwdef` and allows us to provide a constructor with keyword arguments and default values.
# It also allows us to validate the values of our parameters:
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
function (params::RadonPreprocessingParameters)(::Type{<:AbstractRadonAlgorithm}, data::AbstractArray{T, 4}) where {T}
  frames = isempty(params.frames) ? (1:size(data, 4)) : params.frames
  data = data[:, :, :, frames]
  
  if params.numAverages > 1
    data = reshape(data, size(data)[1:3]..., params.numAverages, :)
    data = dropdims(mean(data, dims = 4), dims = 4)
  end

  return data
end

# The number of frames a selection gives, for example to average all selected frames into one:
framecount(frames) = length(frames)

# Both of our reconstructions need the projector of [CTOperators.jl](https://github.com/JuliaImageRecon/CTOperators.jl)
# for an image of a given shape and a parallel beam with given angles. The number of detector cells `nu` comes from
# the data; the detector has one row per slice:
using CTOperators
function radonoperator(shape::NTuple{3, Int}, angles, nu::Int)
  image = GridGeometry(shape; center = (0, 0, 0))
  geometry = parallel_beam(; angles, nu, nv = shape[3], du = 1.0, dv = 1.0)
  return JosephProjector(image, geometry)
end

# ## Defining the modality
# Plans of our algorithms are saved to files and loaded by name. For that, our package defines a type for its imaging
# modality, a registry with the folders of its plan files and the modules whose types the plans may contain, and the
# trait that gives our algorithms their modality:
using RegularizedLeastSquares
struct Radon <: AbstractModality end
const PLANS = PlanRegistry(paths = [joinpath(@__DIR__, "..", "..", "plans")],
  modules = [@__MODULE__, RegularizedLeastSquares])
AbstractImageReconstruction.registry(::Radon) = PLANS
AbstractImageReconstruction.modality(::Type{<:AbstractRadonAlgorithm}) = Radon()

# The registry is a constant of the package, here with the folder `plans` of this documentation; a package keeps its
# plans in a folder next to its source, such as `joinpath(@__DIR__, "..", "plans")`. The modality is also the style
# with which values of our package are saved, see the how-tos on saving and registering plans.

# ## Reconstructing images
# A user of our package should be able to reconstruct images by calling the `reconstruct` function. This function takes an algorithm and any number of inputs and returns the reconstructed image.
# Internally, `reconstruct` waits for the turn of the algorithm and then calls the `perform` method of the algorithm. Calls on one algorithm run one at a time, first in, first out.
# Most of the boilerplate of an algorithm is generated by the `@reconstruction` macro, as we will see in this example.
