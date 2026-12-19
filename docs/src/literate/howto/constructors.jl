include("../../literate/example/example_include_all.jl") #hide
# # Custom Constructors and Preparation

# The `@reconstruction` macro generates a keyword constructor and a positional constructor over the fields of an
# algorithm. `build` uses the keyword constructor to create an algorithm from a `RecoPlan`. Three mechanisms customize how
# an algorithm is constructed:

# - The `@validate` block checks the fields in the keyword constructor
# - `prepare` computes results of an algorithm after it is built
# - State fields hold the results that `prepare` computes
# - Custom constructors resolve type parameters from settings

# ## Validating fields

# Like `@parameter`, the `@reconstruction` macro accepts a `@validate` block. Within the block, the fields are available
# as variables:

@reconstruction struct ThresholdAlgorithm <: AbstractImageReconstructionAlgorithm
  min_value::Float64 = 0.0
  max_value::Float64 = 1.0

  @validate begin
    max_value > min_value || throw(ArgumentError("max_value must be greater than min_value"))
  end
end
AbstractImageReconstruction.perform(algo::ThresholdAlgorithm, data) = clamp.(data, algo.min_value, algo.max_value)

algo = ThresholdAlgorithm(min_value = 0.2)
reconstruct(algo, [0.0, 0.5, 2.0])

# Invalid settings are rejected by the keyword constructor, and thus also by `build`:

try
  ThresholdAlgorithm(min_value = 1.0, max_value = 0.5)
catch e
  e
end

# ## Preparing an algorithm

# `build` calls `AbstractImageReconstruction.prepare(algo)` after it constructed an algorithm. `prepare` runs once per
# `build`, before the first reconstruction, and in a turn of the algorithm, so no reconstruction runs at the same time.
# An algorithm can use it to check or log its configuration:

@reconstruction struct LoggingAlgorithm <: AbstractImageReconstructionAlgorithm
  factor::Float64 = 2.0
end
AbstractImageReconstruction.perform(algo::LoggingAlgorithm, data) = algo.factor .* data
function AbstractImageReconstruction.prepare(algo::LoggingAlgorithm)
  @info "Prepared algorithm with factor $(algo.factor)"
end

plan = RecoPlan(LoggingAlgorithm; factor = 3.0)
algo = build(plan)
reconstruct(algo, [1.0, 2.0])

# ## Holding state

# Data that an algorithm derives from its steps and settings, such as an operator or a normalization, can be held in a
# state field. `@state` marks a field as state and requires a default. The generated constructors set state fields to
# their defaults, and `prepare` fills them:

@reconstruction mutable struct NormalizedAlgorithm <: AbstractImageReconstructionAlgorithm
  reference::Vector{Float64} = [1.0, 2.0, 2.0]
  "Norm of the reference, computed by `prepare`"
  @state norm::Float64 = 0.0
end
AbstractImageReconstruction.perform(algo::NormalizedAlgorithm, data) = data ./ algo.norm
function AbstractImageReconstruction.prepare(algo::NormalizedAlgorithm)
  algo.norm = sqrt(sum(abs2, algo.reference))
end

algo = build(RecoPlan(NormalizedAlgorithm))
reconstruct(algo, [3.0, 6.0])

# State fields are not properties of plans: plans, plan files and paths only see the steps and settings.
propertynames(toPlan(algo))

# Since state is derived from the other fields, `==`, `hash`, `show` and cache keys of an algorithm ignore it. Steps may
# also write state during `reconstruct`, since the calls on one algorithm run one at a time. An immutable algorithm
# holds state only in mutable containers, such as a `Ref` or a `Dict`.

# Each `build` creates a new algorithm and computes its state anew. To keep an expensive result across rebuilds and
# across the algorithms built from a plan, `prepare` computes it with a cached call, see
# [Caching Results](caching.md).

# ## Using a custom constructor for type-dependent construction

# When the type parameters of an algorithm depend on the value of a setting, we need a custom constructor.
# We disable the generated constructors and write a keyword constructor ourselves:

@reconstruction constructor = false struct PrecisionAlgorithm{T <: AbstractFloat} <: AbstractImageReconstructionAlgorithm
  scale::T
  use_float32::Bool
end

# The macro adds a hidden field to the struct. A custom constructor passes `@reconstruction_internals` for it as the last
# argument:
function PrecisionAlgorithm(; scale = 1.0, use_float32 = false)
  T = use_float32 ? Float32 : Float64
  return PrecisionAlgorithm{T}(T(scale), use_float32, @reconstruction_internals PrecisionAlgorithm)
end
AbstractImageReconstruction.perform(algo::PrecisionAlgorithm{T}, data) where {T} = algo.scale .* T.(data)

algo = PrecisionAlgorithm(scale = 2.0, use_float32 = true)
reconstruct(algo, [1.0, 2.0])

# Since `build` calls the keyword constructor, plans of such an algorithm work as usual:
plan = toPlan(algo)
plan.use_float32 = false
typeof(build(plan))
