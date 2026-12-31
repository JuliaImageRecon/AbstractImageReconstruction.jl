include("../../literate/example/example_include_all.jl") #hide
# # Validate and Compute State

# The `@reconstruction` macro generates a keyword constructor and a positional constructor over the fields of an
# algorithm. An algorithm is ready to use once it is constructed, directly or with `build` from a `RecoPlan`, which
# calls the keyword constructor. Three mechanisms customize the construction:

# - The `@validate` block checks the fields in the keyword constructor
# - `initstate` computes the state fields of an algorithm from its other fields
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

# All failed checks are reported, not only the first one. `build` collects them over the whole plan, together with the
# required properties without value, and throws `PlanErrors`. Its field `errors` holds one `PlanError` per error with
# the path of the property, so that a frontend can show each message at the input it belongs to:

@parameter struct GridParameters{F, S} <: AbstractImageReconstructionParameters
  shape::Tuple{Int, Int}
  fov::F = nothing
  spacing::S = nothing

  @validate begin
    @assert all(>(0), shape) "shape must be positive"
    @assert isnothing(fov) || isnothing(spacing) "give either fov or spacing, not both"
  end
end

plan = RecoPlan(GridParameters; shape = (0, 8), fov = (1, 1), spacing = (1, 1))
try
  build(plan)
catch e
  showerror(stdout, e)
end

# ## Holding state

# Data that an algorithm derives from its steps and settings, such as an operator or a normalization, is held in a
# state field, marked with `@state`. The generated constructors call `AbstractImageReconstruction.initstate` with the
# type and the other fields as a `NamedTuple`, and set the state fields it returns:

@reconstruction struct NormalizedAlgorithm <: AbstractImageReconstructionAlgorithm
  reference::Vector{Float64} = [1.0, 2.0, 2.0]
  "Norm of the reference"
  @state norm::Float64
end
AbstractImageReconstruction.perform(algo::NormalizedAlgorithm, data) = data ./ algo.norm
AbstractImageReconstruction.initstate(::Type{<:NormalizedAlgorithm}, fields) =
  (; norm = sqrt(sum(abs2, fields.reference)))

algo = NormalizedAlgorithm()
reconstruct(algo, [3.0, 6.0])

# A state field with a default, `@state name::T = default`, takes its default if `initstate` does not return it. A
# state field without default that `initstate` does not return is an error. Without a method of `initstate`, all
# state fields take their defaults.

# State fields are not properties of plans: plans, plan files and paths only see the steps and settings.
propertynames(toPlan(algo))

# Since state is derived from the other fields, `==`, `hash`, `show` and cache keys of an algorithm ignore it.

# ## Inferring type parameters from state

# The constructors compute the state before they construct the struct, so a type parameter of the algorithm can be
# the type of a state value. Here the type of the operator is a parameter, without a custom constructor:

@reconstruction struct ScaledAlgorithm{O} <: AbstractImageReconstructionAlgorithm
  scale::Float64 = 2.0
  n::Int = 2
  @state operator::O
end
AbstractImageReconstruction.initstate(::Type{<:ScaledAlgorithm}, fields) =
  (; operator = fields.scale * ones(fields.n, fields.n))
AbstractImageReconstruction.perform(algo::ScaledAlgorithm, data) = algo.operator * data

algo = ScaledAlgorithm()
typeof(algo)

# ## Caching state

# `initstate` runs with the cache stores of the new algorithm in scope, so cached steps and calls in it keep expensive
# results across constructions (see [Cache Results](caching.md)). With the scope `:shared`, the algorithms
# constructed in one `withcaches` context reuse the result:

expensiveoperator(n) = ones(n, n)

@reconstruction struct CachedOperatorAlgorithm <: AbstractImageReconstructionAlgorithm
  n::Int = 2
  factor::Float64 = 1.0
  @state operator::Matrix{Float64}
end
AbstractImageReconstruction.initstate(::Type{<:CachedOperatorAlgorithm}, fields) =
  (; operator = @cached :shared expensiveoperator(fields.n))
AbstractImageReconstruction.perform(algo::CachedOperatorAlgorithm, data) = algo.factor * algo.operator * data

store = CacheStore()
algos = withcaches(store) do
  [CachedOperatorAlgorithm(factor = factor) for factor in [1.0, 2.0]]
end
algos[1].operator === algos[2].operator

# A plan is one way to provide such a context: `build` constructs the algorithms of a plan in `withcaches` with the
# store of the plan, so all algorithms built from it reuse the result:
plan = RecoPlan(CachedOperatorAlgorithm)
for factor in [1.0, 2.0, 3.0]
  plan.factor = factor
  reconstruct(build(plan), [1.0, 1.0])
end

# The operator was computed once for the three algorithms and found twice:
cacheinfo(plan)

# ## Computing state from the inputs

# State that needs the inputs of a reconstruction, for example a measurement, cannot be computed at construction. It
# is computed in `perform`, best with a cached step or call, which computes again only for other inputs. Alternatively,
# `perform` writes it into a state field, since calls on one algorithm run one at a time:

@reconstruction mutable struct BackgroundAlgorithm <: AbstractImageReconstructionAlgorithm
  "Background, taken from the first data"
  @state background::Union{Nothing, Vector{Float64}} = nothing
end
function AbstractImageReconstruction.perform(algo::BackgroundAlgorithm, data)
  isnothing(algo.background) && (algo.background = copy(data))
  return data .- algo.background
end

algo = BackgroundAlgorithm()
reconstruct(algo, [1.0, 2.0])
reconstruct(algo, [2.0, 4.0])

# An immutable algorithm holds such state in a mutable container, such as a `Ref` or a `Dict`.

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

# A custom constructor computes the state itself. Cached steps and calls for it run in
# `AbstractImageReconstruction.withinternals` with the type and the internals, which puts the stores of the new
# algorithm in scope:

@reconstruction constructor = false struct CustomStateAlgorithm <: AbstractImageReconstructionAlgorithm
  n::Int
  @state operator::Matrix{Float64}
end
function CustomStateAlgorithm(; n = 2)
  internals = @reconstruction_internals CustomStateAlgorithm
  operator = AbstractImageReconstruction.withinternals(() -> @cached(:shared, expensiveoperator(n)),
                                                      CustomStateAlgorithm, internals)
  return CustomStateAlgorithm(n, operator, internals)
end

CustomStateAlgorithm(n = 3).operator
