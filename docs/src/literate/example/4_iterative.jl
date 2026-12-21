isdefined(@__MODULE__, :Radon) || include("../../literate/example/1_interface.jl") #hide
export AbstractIterativeRadonReconstructionParameters, IterativeRadonReconstructionParameters, IterativeRadonAlgorithm #hide

# # Iterative Reconstruction
# In this section we implement a more complex iterative reconstruction algorithm. 
# We will use iterative solvers provided by [RegularizedLeastSquares.jl](https://github.com/JuliaImageRecon/RegularizedLeastSquares.jl). These solvers have a variety of arguments; in this example we will just focus on the parameters for the number of iterations and regularization.
# Each solver requires either a matrix or a matrix-free linear operator which implements multiplication with a vector as input. The projector of CTOperators is such an operator.
# The solvers also use the normal operator `adjoint(op) * op`, which `normalOperator` of [LinearOperatorCollection.jl](https://github.com/JuliaImageRecon/LinearOperatorCollection.jl) provides.


# ## Defining parameters and processing steps
# We will start by defining the parameters for the algorithm and the processing steps. Afterwards we can implement the algorithm itself. Since we will use the same preprocessing as for the direct reconstruction, we can reuse the parameters and processing steps and jump directly to the iterative parameters:
using RegularizedLeastSquares, LinearOperatorCollection
abstract type AbstractIterativeRadonReconstructionParameters <: AbstractRadonReconstructionParameters end
@parameter struct IterativeRadonReconstructionParameters{T, S <: AbstractLinearSolver, R <: AbstractRegularization, N} <: AbstractIterativeRadonReconstructionParameters
  eltype::Type{T} = Float64
  solver::Type{S}
  iterations::Int64
  reg::Vector{R}
  shape::NTuple{N, Int64}
  angles::Vector{Float64}
end
# The parameters of this struct can be grouped into three categories. The solver type just specifies which solver to use. The number of iterations and the regularization term could be abstracted into a nested `AbstractRadonParameters` which describes the parameters for the solver. Lastly the shape and angles are required to construct the linear operator.

# The regularization terms are structs of RegularizedLeastSquares. Plan files hold values that the modality knows how to
# write, so our modality `Radon` saves the terms with `lower` and reads them with `lift`. The fields describe each term,
# so StructUtils converts a term to a dictionary of its fields and back. `StructUtils.make` builds a type without
# fields, such as `PositiveRegularization`, by calling `lift`, so `lift` returns `T()` for such a type itself:
using AbstractImageReconstruction.StructUtils
StructUtils.lower(::Radon, reg::AbstractRegularization) = StructUtils.make(Dict{String, Any}, reg)
function StructUtils.lift(::Radon, ::Type{T}, source::AbstractDict) where {T <: AbstractRegularization}
  Base.issingletontype(T) && return T(), source
  return StructUtils.make(Radon(), T, source)
end
# `StructUtils.make` calls the type it gets, here `L2Regularization{Float64}`, with the fields. `L2Regularization` only
# has a constructor without type parameters, so it gets its own `lift`, which calls that constructor:
StructUtils.lift(::Radon, ::Type{<:L2Regularization}, source::AbstractDict) = L2Regularization(source["λ"]), source
# Since `reg` has an abstract element type, AbstractImageReconstruction saves the type of each term with it and calls
# `lift` with that type.

# We write the reconstruction step with the operator as a given argument. The solver works on vectors, hence `vec` and the reshaping into the result:
function (params::IterativeRadonReconstructionParameters{T})(::Type{<:AbstractIterativeRadonAlgorithm}, op, data::AbstractArray{T, 4}) where {T}
  solver = createLinearSolver(params.solver, op; AHA = normalOperator(op), iterations = params.iterations, reg = params.reg)

  result = similar(data, params.shape..., size(data, 4))

  for i = 1:size(data, 4)
    result[:, :, :, i] = solve!(solver, vec(data[:, :, :, i]))
  end

  return result
end

# Keeping the operator separate from the solver step makes it possible to reuse an operator for several reconstructions, for example when only the number of iterations changes.

# ## Defining the algorithm
# Similar to the direct reconstruction algorithm, we want our iterative algorithm to accept both preprocessing and reconstruction parameters:
@reconstruction struct IterativeRadonAlgorithm{P <: AbstractRadonPreprocessingParameters, R <: AbstractIterativeRadonReconstructionParameters} <: AbstractIterativeRadonAlgorithm
  pre::P
  reco::R
end

# In `perform` we create the operator with the `radonoperator` function of the interface section and pass it to the reconstruction step:
function AbstractImageReconstruction.perform(algo::IterativeRadonAlgorithm, data::AbstractArray{T, 4}) where {T}
  sinograms = algo.pre(IterativeRadonAlgorithm, data)
  op = radonoperator(algo.reco.shape, algo.reco.angles, size(sinograms, 1))
  return algo.reco(IterativeRadonAlgorithm, op, sinograms)
end

# This algorithm has no state fields: every field is a step or a setting, and the operator is computed from the parameters in each call.
# The how-tos on custom constructors and on caching show how an algorithm keeps such results.
# If our algorithms require parametric types that the keyword constructor cannot infer, we can also create custom constructors. See the how-to on custom constructors for more information.