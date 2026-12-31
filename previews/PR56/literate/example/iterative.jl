export AbstractIterativeRadonReconstructionParameters, IterativeRadonReconstructionParameters, IterativeRadonAlgorithm #hide

# ## Writing the iterative step
# [TomographicProblems.jl](https://github.com/JuliaImageRecon/TomographicProblems.jl) solves the reconstruction. It takes a
# description of the problem, and has solvers, penalties and constraints for it. These become the settings of the step,
# together with the number of voxels and the angles:
using TomographicProblems, LinearOperatorCollection
using TomographicProblems: AbstractLinearSolverSpec, AbstractPenalty, AbstractConstraint
using Tomograms: ImageDomain, GridAxis, NumericAxis
abstract type AbstractIterativeRadonReconstructionParameters <: AbstractRadonReconstructionParameters end
@parameter struct IterativeRadonReconstructionParameters <: AbstractIterativeRadonReconstructionParameters
  solver::Type{<:AbstractLinearSolverSpec}
  iterations::Int64
  penalties::Vector{AbstractPenalty} = []
  constraints::Vector{AbstractConstraint} = []
  shape::NTuple{3, Int64}
  angles::Vector{Float64}
end
nothing #hide

# The step gets the projector as an argument, because the algorithm computes it. The image has three dimensions in space
# and one for the frames. Each frame has its own data, so the problem is separated along the frames:
function (params::IterativeRadonReconstructionParameters)(::Type{<:AbstractIterativeRadonAlgorithm}, op, data::AbstractArray{T, 4}) where {T}
  n = size(data, 4)
  grid = GridGeometry(params.shape; center = (0, 0, 0))
  domain = ImageDomain(grid; axes = (x = GridAxis(1), y = GridAxis(2), z = GridAxis(3), frame = NumericAxis(1:n)))
  AHA = normalOperator(op)
  frames = Separable((i, ctx) -> DataTerm(; A = op, AHA, b = vec(data[:, :, :, i])), :frame, n)
  problem = TomographicProblem(domain, frames; storage = Vector{T}, params.penalties, params.constraints)
  return parent(solve(problem, params.solver(; iterations = params.iterations)))
end
nothing #hide

# ## Writing the algorithm
# The algorithm has the same form as the direct one and reuses its preprocessing. Between the two steps, `perform` creates
# the projector for the size of the data:
@reconstruction struct IterativeRadonAlgorithm{P <: AbstractRadonPreprocessingParameters, R <: AbstractIterativeRadonReconstructionParameters} <: AbstractIterativeRadonAlgorithm
  pre::P
  reco::R
end
function AbstractImageReconstruction.perform(algo::IterativeRadonAlgorithm, data::AbstractArray{T, 4}) where {T}
  sinograms = algo.pre(IterativeRadonAlgorithm, data)
  op = radonoperator(algo.reco.shape, algo.reco.angles, size(sinograms, 1))
  return algo.reco(IterativeRadonAlgorithm, op, sinograms)
end
nothing #hide

# The projector is created in every call. [Validate and Compute State](../howto/constructors.md) and
# [Cache Results](../howto/caching.md) show how to keep it.

# ## Saving penalties
# A plan file holds numbers, strings, types, parameters and other common values. For other types, the modality defines how
# a value is written, with `lower`, and read, with `lift`. We do so for the penalty `L2` and the constraint
# `PositiveProjection`. The first one is described by its fields, the second one has none:
using AbstractImageReconstruction.StructUtils
StructUtils.lower(::Radon, x::L2) = StructUtils.make(Dict{String, Any}, x)
StructUtils.lower(::Radon, x::PositiveProjection) = StructUtils.make(Dict{String, Any}, x)
StructUtils.lift(::Radon, ::Type{T}, source::AbstractDict) where {T <: L2} = StructUtils.make(Radon(), T, source)
StructUtils.lift(::Radon, ::Type{PositiveProjection}, source::AbstractDict) = PositiveProjection(), source
nothing #hide
