include("../../literate/example/1_interface.jl") #hide
using RadonKA #hide
export AbstractIterativeRadonReconstructionParameters, IterativeRadonReconstructionParameters, IterativeRadonAlgorithm, radonoperator #hide

# # Iterative Reconstruction
# In this section we implement a more complex iterative reconstruction algorithm. 
# We will use iterative solvers provided by [RegularizedLeastSquares.jl](https://github.com/JuliaImageRecon/RegularizedLeastSquares.jl). These solvers have a variety of arguments; in this example we will just focus on the parameters for the number of iterations and regularization.
# Each solver requires either a matrix or a matrix-free linear operator which implements multiplication with a vector as input. We will use [LinearOperatorCollection.jl](https://github.com/JuliaImageRecon/LinearOperatorCollection.jl), which implements a wrapper around RadonKA.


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

# We construct the linear operator in a separate function and write the reconstruction step with the operator as a given argument:
radonoperator(params::AbstractIterativeRadonReconstructionParameters) = RadonOp(params.eltype; shape = params.shape, angles = params.angles)

function (params::IterativeRadonReconstructionParameters{T})(::Type{<:AbstractIterativeRadonAlgorithm}, op, data::AbstractArray{T, 4}) where {T}
  solver = createLinearSolver(params.solver, op; iterations = params.iterations, reg = params.reg)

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

# In `perform` we create the operator and pass it to the reconstruction step:
function AbstractImageReconstruction.perform(algo::IterativeRadonAlgorithm, data::AbstractArray{T, 4}) where {T}
  sinograms = algo.pre(IterativeRadonAlgorithm, data)
  op = radonoperator(algo.reco)
  return algo.reco(IterativeRadonAlgorithm, op, sinograms)
end

# Algorithms have no state fields: every field is a step or a setting. The operator is computed from the parameters in each call.
# If our algorithms require parametric types that the keyword constructor cannot infer, we can also create custom constructors. See the how-to on custom constructors for more information.