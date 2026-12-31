include("../../literate/example/example_include_all.jl") #hide

# # Cache Results

# Results that are expensive to compute from the settings, such as the projector of the iterative Radon reconstruction
# or a system matrix loaded from a file, can be cached. A cache keeps them across runs and constructions of algorithms,
# while a state field (see [Validate and Compute State](constructors.md)) holds data of one algorithm. The `@cached` macro
# declares a cache for a step or for a single call. A sweep over a solver parameter then reuses the operator.

# ## Caching a call

# The iterative algorithm of the example computes its operator in every reconstruction. We write a variant that
# caches this call. `@cached` takes a scope, options and the call:
@reconstruction struct CachedRadonAlgorithm{P <: AbstractRadonPreprocessingParameters,
                                             R <: AbstractIterativeRadonReconstructionParameters} <:
                      AbstractIterativeRadonAlgorithm
  pre::P
  reco::R
end

function AbstractImageReconstruction.perform(algo::CachedRadonAlgorithm, data::AbstractArray{T, 4}) where {T}
  sinograms = algo.pre(CachedRadonAlgorithm, data)
  op = @cached :shared maxsize=2 radonoperator(algo.reco.shape, algo.reco.angles, size(sinograms, 1))
  return algo.reco(CachedRadonAlgorithm, op, sinograms)
end

# The result is cached for each combination of the function and its arguments, here the shape, the angles and the
# number of detector cells. A change of one of them computes a new operator. `maxsize = 2` keeps the two most
# recently used operators; the default is one. The cache is named after the function, `radonoperator`.
#
# A cache can hold results of any type, so Julia cannot infer the type of the result. This only matters if the calling
# function computes with the result in a loop of its own. In this case, state the type, for example
# `(@cached :shared f(x))::Matrix{Float64}` for a call or `(p::Step)(...)::Matrix{Float64}` for a step.

# ## Choosing a scope

# The scope `:algorithm` keeps the results in a store of the algorithm, shared by its runs only. The scope `:shared`
# keeps them in the store of the context in which the algorithm was constructed: `withcaches(f, store)` constructs the
# algorithms in `f` with the `CacheStore` `store`, and all of them share their `:shared` results. An algorithm
# constructed outside of `withcaches` keeps its `:shared` results in its own store; this holds also for algorithms
# nested in another by direct construction, which share their `:shared` results only when constructed in one
# `withcaches` context.
pre = RadonPreprocessingParameters(frames = collect(1:1))
store = CacheStore()
for iterations in [1, 2]
  reco = IterativeRadonReconstructionParameters(; angles, iterations,
    shape = size(images)[1:3], penalties = [L2(0.001)], solver = CGNRSpec)
  algo = withcaches(() -> CachedRadonAlgorithm(pre, reco), store)
  reconstruct(algo, sinograms)
end

# `cacheinfo` lists the caches of a store or of an algorithm with their hits, misses, number of results, maximum size
# and memory use. The operator was computed once and found once:
cacheinfo(store)

# ## Sweeping a solver parameter

# A plan provides the store for the algorithms built from it: `build` constructs them in `withcaches` with the store of
# the plan, which its copies share. We sweep over the number of iterations. Each `build` creates a new algorithm, but
# all of them use the operator cached in the plan:
pre = RecoPlan(RadonPreprocessingParameters; frames = collect(1:1))
reco = RecoPlan(IterativeRadonReconstructionParameters; angles,
  shape = size(images)[1:3], iterations = 1, penalties = [L2(0.001)], solver = CGNRSpec)
plan = RecoPlan(CachedRadonAlgorithm; pre, reco)

for iterations in [1, 2, 5]
  plan.reco.iterations = iterations
  algo = build(plan)
  reconstruct(algo, sinograms)
end

# The operator was computed once and found twice:
cacheinfo(plan)

# Sweeps with `PlanSweep` work the same way, since copies of a plan share its caches. With a name, `cacheinfo` returns
# the entry of that cache:
for sweepplan in @plan_sweep(plan.reco.iterations = [3, 4])
  reconstruct(build(sweepplan), sinograms)
end
cacheinfo(plan, :radonoperator).hits

# ## Caching a step

# A step, a method of a callable parameter, is cached by putting `@cached` in front of its definition. Here a step
# computes the operator from its own settings:
@parameter struct RadonOperatorParameters <: AbstractRadonParameters
  shape::NTuple{3, Int}
  angles::Vector{Float64}
end

@cached :shared function (params::RadonOperatorParameters)(::Type{<:AbstractRadonAlgorithm}, nu::Int)
  return radonoperator(params.shape, params.angles, nu)
end

# The result is cached for each combination of the parameters, the algorithm type and the inputs. The cache is named
# after the parameter type, `RadonOperatorParameters`. Long and short method definitions, `where` clauses, default
# arguments, keyword arguments and `return` are supported.

# Results are only cached within a run of an algorithm, in `reconstruct` and in `lock(f, algo)`, and in `initstate`
# during its construction. Outside of these the step computes its result each time:
opparams = RadonOperatorParameters(shape = size(images)[1:3], angles = angles)
opparams(CachedRadonAlgorithm, 48) === opparams(CachedRadonAlgorithm, 48)

# Within a run, the second call finds the result of the first:
algo = build(plan)
op1 = lock(() -> opparams(CachedRadonAlgorithm, 48), algo)
op2 = lock(() -> opparams(CachedRadonAlgorithm, 48), algo)
op1 === op2

# The scope `:shared` requires a step that takes the algorithm type. A step that takes the algorithm instance can only
# use the scope `:algorithm`.

# ## Keying arrays

# Arrays, such as the angles, enter a key with a digest of their elements. The digest reads the whole array on every
# call, which takes about 4 seconds per GB, so a very large array logs a warning. For such an array, the option `key`
# lists the values that determine it instead. As an example, we store the sinograms in a file and load them with a
# cached call:
struct SinogramFile
  path::String
  size::NTuple{4, Int}
end

function loadsinograms(file::SinogramFile)
  data = Array{Float32}(undef, file.size)
  return read!(file.path, data)
end

file = SinogramFile(joinpath(mktempdir(), "sinograms.bin"), size(sinograms))
write(file.path, sinograms)
nothing #hide

# The file enters the key by `cachekey`, which packages define for their types. Here, the path and the time of the
# last change identify the contents:
AbstractImageReconstruction.cachekey(file::SinogramFile) = (file.path, mtime(file.path))

# The algorithm loads the data and passes them to a cached preprocessing call:
@reconstruction struct FileRadonAlgorithm{P <: AbstractRadonPreprocessingParameters} <: AbstractRadonAlgorithm
  pre::P
end

function AbstractImageReconstruction.perform(algo::FileRadonAlgorithm, file::SinogramFile)
  data = @cached :shared loadsinograms(file)
  return @cached :shared name=:preprocessing key=(algo.pre, file) algo.pre(FileRadonAlgorithm, data)
end

fileplan = RecoPlan(FileRadonAlgorithm; pre = RecoPlan(RadonPreprocessingParameters; numAverages = 5))
filealgo = build(fileplan)
averaged = reconstruct(filealgo, file)
reconstruct(filealgo, file) === averaged

# The option `name` names the cache `preprocessing`; without it, the call would name it `pre`. The option `key` replaces
# the whole default key. The data are determined by the file, so the key contains the file and not the data, and the
# second run does not read them for the key. The key must contain everything the result depends on: without `algo.pre`,
# another number of averages would return the old result.

# There are several ways to key such an array:
# - The `key` option replaces the default key by an expression of the arguments.
# - `byidentity(x)` keys `x` by its identity. This promises that `x` is not changed in place.
# - `bycontents(x)` keys `x` by its contents, also if its type has a `cachekey`, and without a warning.
#
# In a call, an argument can be wrapped directly; the function receives the array itself:
lock(() -> (@cached :algorithm sum(bycontents(sinograms))), filealgo)
#-
lock(() -> (@cached :algorithm maximum(byidentity(sinograms))), filealgo)

# The option `key` lists what identifies the result, here only the size of the array:
lock(() -> (@cached :algorithm key = (size(sinograms),) length(sinograms)), filealgo)

# For a step, `@cached :shared key = (params, nu) function (params::P)(::Type{<:A}, nu, S)` ignores the argument `S`.

# A modality selects the `cachekey` methods that apply: a package defines a subtype of `AbstractModality`, returns
# it from `AbstractImageReconstruction.modality` for its algorithm types, and defines
# `AbstractImageReconstruction.cachekey(::MyModality, x)`.

# ## Sizing and emptying caches

# `cachesize!` overrides the `maxsize` of a cache for a store, a plan or an algorithm; a size of zero turns the cache
# off:
cachesize!(plan, :radonoperator, 4)
cacheinfo(plan, :radonoperator).maxsize

# `empty!` drops the results of one cache and resets its counts, `emptycaches!` drops the results of all caches:
empty!(plan, :radonoperator)
emptycaches!(fileplan)
cacheinfo(fileplan)

# A cached step contains a version of its method in its key: after a redefinition, for example with Revise, it
# computes its result again. A cached call keys the function, not its methods: after a function used in a cached
# call is redefined, `emptycaches!` drops the results computed before. Likewise after a file read in a cached step
# changes in a way that its `cachekey` does not show.

# Each computed result logs a debug message with the name and the scope of its cache, shown for example with
# `ENV["JULIA_DEBUG"] = AbstractImageReconstruction`.
