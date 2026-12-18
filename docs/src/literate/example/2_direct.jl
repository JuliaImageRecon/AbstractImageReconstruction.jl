include("../../literate/example/1_interface.jl") #hide
using RadonKA #hide
export AbstractDirectRadonReconstructionParameters, RadonFilteredBackprojectionParameters, RadonBackprojectionParameters, DirectRadonAlgorithm #hide

# # Direct Reconstruction
# To implement our direct reconstruction algorithms we need to define a few more methods and types. We will start by defining the parameters for the backprojection and for the filtered backprojection. Afterwards we can implement the algorithm itself.

# ## Defining parameters and processing steps
# For convenience we first introduce a new abstract type for the direct reconstruction parameters:
abstract type AbstractDirectRadonReconstructionParameters <: AbstractRadonReconstructionParameters end
# The backprojection parameters are simple and only contain the angles:
@parameter struct RadonBackprojectionParameters <: AbstractDirectRadonReconstructionParameters
  angles::Vector{Float64}
end

# The filtered backprojection parameters are more complex and contain the angles and optionally the filter which should be used:
@parameter struct RadonFilteredBackprojectionParameters <: AbstractDirectRadonReconstructionParameters
  angles::Vector{Float64}
  filter::Union{Nothing, Vector{Float64}} = nothing
end
# Since we have defined no default values for the angles, they are required to be set by the user. A more advanced implementation would also allow for the geometry to be set.

# Next we will implement the processing steps for both of our backprojection variants. Since RadonKA.jl expects 2D or 3D arrays we have to transform our time series accordingly.
function (params::AbstractDirectRadonReconstructionParameters)(algoT::Type{<:AbstractDirectRadonAlgorithm}, data::AbstractArray{T, 4}) where {T}
  result = []
  for i = 1:size(data, 4)
    push!(result, params(algoT, view(data, :, :, :, i)))
  end
  return cat(result..., dims = 4)
end
(params::RadonBackprojectionParameters)(::Type{<:AbstractDirectRadonAlgorithm}, data::AbstractArray{T, 3}) where {T} = RadonKA.backproject(data, params.angles)
(params::RadonFilteredBackprojectionParameters)(::Type{<:AbstractDirectRadonAlgorithm}, data::AbstractArray{T, 3}) where {T} = RadonKA.backproject_filtered(data, params.angles; filter = params.filter)

# ## Defining the algorithm
# An algorithm is written like a parameter struct: its fields are its steps and settings. We want our algorithm to accept any combination of our preprocessing and direct reconstruction parameters.
# We define the algorithm type using the `@reconstruction` macro:
@reconstruction struct DirectRadonAlgorithm{P <: AbstractRadonPreprocessingParameters, R <: AbstractDirectRadonReconstructionParameters} <: AbstractDirectRadonAlgorithm
  pre::P
  reco::R
end

# The macro generates:
# - The struct with one hidden field for the internals of the algorithm, such as the queue in which calls of `reconstruct` wait for their turn
# - A keyword constructor `DirectRadonAlgorithm(; pre, reco)` and a positional constructor `DirectRadonAlgorithm(pre, reco)`
# - The method `AbstractImageReconstruction.internals`, which returns the hidden field

# It's also possible to write algorithms without the macro, see [`AbstractImageReconstructionAlgorithm`](@ref).

# The reconstruction itself is the method `perform`. It passes the data through the steps and gives each step the type of the algorithm without its type parameters:
function AbstractImageReconstruction.perform(algo::DirectRadonAlgorithm, data::AbstractArray{T, 4}) where {T}
  sinograms = algo.pre(DirectRadonAlgorithm, data)
  return algo.reco(DirectRadonAlgorithm, sinograms)
end

# Our steps dispatch on `Type{<:AbstractDirectRadonAlgorithm}`, so `DirectRadonAlgorithm` selects the methods we defined above.
# Users call `reconstruct(algo, data)`, which waits until earlier calls on the same algorithm are done and then calls `perform`.
# A chain of steps like this one can also be defined as a parameter with the [`@chain`](@ref) macro.