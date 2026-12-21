# Caching with @cached: both forms, scopes and stores, keys, origins, guarantees, sizes and information. Computations
# are counted with `tick!` inside the cached functions. Every test that could deadlock runs with a timeout.

# Counters
const CACHE_TICKS = Dict{Symbol, Int}()
const CACHE_TICKS_LOCK = ReentrantLock()
tick!(name::Symbol) = lock(() -> (CACHE_TICKS[name] = get(CACHE_TICKS, name, 0) + 1), CACHE_TICKS_LOCK)
ticks(name::Symbol) = lock(() -> get(CACHE_TICKS, name, 0), CACHE_TICKS_LOCK)
reset_ticks!() = lock(() -> empty!(CACHE_TICKS), CACHE_TICKS_LOCK)

# `cacheinfo` gives one entry per cache with the properties name, scope, hits, misses, entries, maxsize and bytes
function cacheentries(x)
  info = cacheinfo(x)
  return info isa AbstractDict ? collect(values(info)) : collect(info)
end
function cacheentry(x, name::Symbol)
  found = filter(e -> e.name === name, cacheentries(x))
  return isempty(found) ? nothing : only(found)
end
nentries(x, name::Symbol) = (e = cacheentry(x, name); e === nothing ? 0 : e.entries)

# The error a call throws (unwrapped from task failures), or `nothing`
function thrown(f)
  try
    f()
  catch err
    return root_exception(err)
  end
  return nothing
end
errmessage(err) = sprint(showerror, err)

const CACHE_JLARRAYS = Base.find_package("JLArrays") === nothing ? nothing : Base.require(Main, :JLArrays)

abstract type AbstractCacheTestAlgo <: AbstractTestBase end
abstract type AbstractCacheTestParameters <: AbstractTestParameters end

# Calls the function it is given with the algorithm, in a run of the algorithm
@reconstruction struct CacheProbeAlgo{A, B} <: AbstractCacheTestAlgo
  a::A = nothing
  b::B = nothing
end
AIR.perform(algo::CacheProbeAlgo, f::Function) = f(algo)

@reconstruction struct CacheOtherAlgo <: AbstractCacheTestAlgo
  label::Int = 0
end
AIR.perform(algo::CacheOtherAlgo, f::Function) = f(algo)

inrun(algo, f) = reconstruct(algo, _ -> f())

function planned(; kwargs...)
  plan = RecoPlan(CacheProbeAlgo; kwargs...)
  return plan, build(plan)
end

# Steps

@parameter struct CacheLongParams <: AbstractCacheTestParameters
  factor::Int = 2
end
# Long form with a default argument, a keyword argument and an early return
@cached :shared maxsize=10 function (p::CacheLongParams)(::Type{<:AbstractCacheTestAlgo}, x, y = 1; scale = 1)
  tick!(:long)
  x < 0 && return -1
  return p.factor * x * y * scale
end

@parameter struct CacheShortParams <: AbstractCacheTestParameters
  offset::Int = 1
end
# Short form
@cached :shared maxsize=10 (p::CacheShortParams)(::Type{<:AbstractCacheTestAlgo}, x) = (tick!(:short); x + p.offset)

@parameter struct CacheGenericParams{T <: Real} <: AbstractCacheTestParameters
  scale::T = 1.0
end
# Type parameters and a where clause
@cached :algorithm maxsize=4 function (p::CacheGenericParams{T})(::Type{A},
                                                                   x::Vector{S}) where {T, A <: AbstractCacheTestAlgo,
                                                                                        S <: Real}
  tick!(:generic)
  return T.(p.scale .* x)
end

@parameter struct CacheInstanceParams <: AbstractCacheTestParameters
  offset::Int = 0
end
# A step that takes the algorithm instance
@cached :algorithm function (p::CacheInstanceParams)(algo::CacheProbeAlgo, x)
  tick!(:instance)
  return x + p.offset
end

@parameter struct CacheNamedParams <: AbstractCacheTestParameters
  n::Int = 1
end
@cached :shared name=:renamed_step function (p::CacheNamedParams)(::Type{<:AbstractCacheTestAlgo}, x)
  tick!(:named)
  return x * p.n
end

@parameter struct CacheKeyParams <: AbstractCacheTestParameters
  n::Int = 1
end
# The key ignores S
@cached :shared key=(p, freqs) maxsize=4 function (p::CacheKeyParams)(::Type{<:AbstractCacheTestAlgo}, freqs, S)
  tick!(:keystep)
  return p.n * sum(freqs) + length(S)
end

@parameter struct CacheArgParams <: AbstractCacheTestParameters
  n::Int = 1
end
@cached :shared function (p::CacheArgParams)(::Type{<:AbstractCacheTestAlgo}, data)
  tick!(:argstep)
  return length(data)
end

@parameter struct CacheRevParams <: AbstractCacheTestParameters
  n::Int = 1
end
@cached :shared function (p::CacheRevParams)(::Type{<:AbstractCacheTestAlgo}, x)
  tick!(:rev1)
  return x
end

@parameter mutable struct CacheMutableParams <: AbstractCacheTestParameters
  v::Int = 1
end

# Calls

cache_call(x, y = 1; scale = 1) = (tick!(:call); x * y * scale)
key_any(x) = (tick!(:keyany); x)
# 1 if the call computes, 0 if it finds the result
function computes(algo, x)
  n = ticks(:keyany)
  inrun(algo, () -> @cached :shared maxsize=1000 key_any(x))
  return ticks(:keyany) - n
end

# State computed with cached steps and calls
@parameter struct CachePrepModel <: AbstractCacheTestParameters
  n::Int = 3
end
@cached :shared function (p::CachePrepModel)(::Type{<:AbstractCacheTestAlgo})
  tick!(:prepmodel)
  return collect(1:p.n)
end
prep_extra(n) = (tick!(:prepextra); n)
@reconstruction struct CachePrepAlgo{M} <: AbstractCacheTestAlgo
  model::M = CachePrepModel()
  @state values::Vector{Int}
end
function AIR.initstate(::Type{<:CachePrepAlgo}, fields::NamedTuple)
  values = fields.model(CachePrepAlgo)
  @cached :algorithm prep_extra(fields.model.n)
  return (; values)
end
AIR.perform(algo::CachePrepAlgo, x) = sum(algo.model(CachePrepAlgo)) + (@cached :algorithm prep_extra(algo.model.n)) + x

# Nesting
inner_work(n, x) = (tick!(:innerwork); n * x)
@reconstruction struct CacheInnerAlgo <: AbstractCacheTestAlgo
  n::Int = 1
end
AIR.perform(algo::CacheInnerAlgo, x) = @cached :algorithm inner_work(algo.n, x)

inner_plan_work(n, x) = (tick!(:innerplanwork); n * x)
@reconstruction struct CachePlanInnerAlgo <: AbstractCacheTestAlgo
  n::Int = 1
end
AIR.perform(algo::CachePlanInnerAlgo, x) = @cached :shared inner_plan_work(algo.n, x)

@reconstruction struct CacheOuterAlgo{I} <: AbstractCacheTestAlgo
  inner::I
end
AIR.perform(algo::CacheOuterAlgo, x) = reconstruct(algo.inner, x) + 1

spawn_work(n) = (tick!(:spawnwork); [n])

# Runs the function it is given in a run of its inner algorithm
@reconstruction struct CacheProbeOuterAlgo{I} <: AbstractCacheTestAlgo
  inner::I
end
AIR.perform(algo::CacheProbeOuterAlgo, f::Function) = reconstruct(algo.inner, f)

# Values for keys
mutable struct CacheOpaque
  v::Int
end
struct CacheValue
  a::Int
  b::Vector{Float64}
end
struct CacheWrapper
  x::Any
end
make_adder(a) = x -> x + a
function make_big_closure()
  A = zeros(2^18)
  return () -> A
end

# Arrays that are not `Array`
struct CacheDeviceArray{T, N} <: AbstractArray{T, N}
  data::Array{T, N}
end
Base.size(a::CacheDeviceArray) = size(a.data)
Base.getindex(a::CacheDeviceArray, i::Int...) = a.data[i...]
Base.setindex!(a::CacheDeviceArray, v, i::Int...) = (a.data[i...] = v)
Base.Array(a::CacheDeviceArray) = copy(a.data)

# Modality
struct CacheTestModality <: AbstractModality end
abstract type AbstractCacheModalityAlgo <: AbstractCacheTestAlgo end
AIR.modality(::Type{<:AbstractCacheModalityAlgo}) = CacheTestModality()
@reconstruction struct CacheModalityAlgo <: AbstractCacheModalityAlgo
  label::Int = 0
end
AIR.perform(algo::CacheModalityAlgo, f::Function) = f(algo)
@reconstruction struct CacheModalityOuterAlgo{I} <: AbstractCacheModalityAlgo
  inner::I
end
AIR.perform(algo::CacheModalityOuterAlgo, f::Function) = reconstruct(algo.inner, f)

mutable struct CacheHandle
  id::Int
  extra::Int
end
AIR.cachekey(::CacheTestModality, h::CacheHandle) = h.id
AIR.cachekey(h::CacheHandle) = (h.id, h.extra)
mutable struct CacheFallbackHandle
  id::Int
end
AIR.cachekey(h::CacheFallbackHandle) = h.id
handle_work(h) = (tick!(:handle); h.id)

# A cachekey that replaces the default of an immutable struct with a large array
struct CacheLabeled
  label::String
  payload::Vector{Float64}
end
AIR.cachekey(x::CacheLabeled) = x.label
# A file-like source whose key is its path and the digest of its data
mutable struct CacheFileLike
  path::String
  data::Vector{Float64}
end
AIR.cachekey(x::CacheFileLike) = (x.path, bycontents(x.data))

# Origins
const CACHE_BIG = 2^18 + 1 # Float64 elements: more than 2 MiB
make_big(n) = (tick!(:makebig); fill(Float64(n), CACHE_BIG))
use_big(S) = (tick!(:usebig); sum(S))
use_big2(S) = (tick!(:usebig2); sum(S))
# A result in an immutable wrapper, as `transpose` gives it
make_wrapped(n) = (tick!(:makewrapped); transpose(fill(Float64(n), CACHE_BIG)))
use_holder(h) = (tick!(:usebig); sum(h.S))
make_pair(n) = (tick!(:makepair); (fill(Float64(n), CACHE_BIG), n))
struct CacheHolder
  S::Vector{Float64}
  n::Int
end
make_holder(n) = (tick!(:makeholder); CacheHolder(fill(Float64(n), CACHE_BIG), n))
make_nested(n) = (tick!(:makenested); ((S = fill(Float64(n), CACHE_BIG),),))
# The result is at depth 0: arrays up to depth 3 below it get origins
make_depth3(n) = (tick!(:makedepth); (((fill(Float64(n), CACHE_BIG),),),))
make_depth4(n) = (tick!(:makedepth); ((((fill(Float64(n), CACHE_BIG),),),),))
pass_through(A) = (tick!(:passthrough); A)
pass_through_tuple(A) = (tick!(:passthrough); (A, 1))

# An array whose elements must not be read
mutable struct CachePoisonArray <: AbstractVector{Float64}
  n::Int
end
const CACHE_POISON_READS = Threads.Atomic{Int}(0)
Base.size(a::CachePoisonArray) = (a.n,)
function Base.getindex(::CachePoisonArray, ::Int)
  Threads.atomic_add!(CACHE_POISON_READS, 1)
  error("an element of a CachePoisonArray was read")
end
make_poison(n) = (tick!(:makepoison); CachePoisonArray(n))
use_poison(P) = (tick!(:usepoison); P.n)

@noinline function cache_weak_result(algo)
  result = inrun(algo, () -> @cached :shared make_big(7))
  return WeakRef(result)
end

# Sweep over a solver parameter (MPIReco use case)
@parameter struct CacheSweepModel <: AbstractCacheTestParameters
  file::String = "a.mdf"
  freqs::Vector{Int} = [1, 2, 3]
end
@cached :shared maxsize=2 function (p::CacheSweepModel)(::Type{<:AbstractCacheTestAlgo})
  tick!(:sweepmodel)
  return fill(Float64(sum(p.freqs)), CACHE_BIG)
end
sweep_prepare(S) = (tick!(:sweepprepare); 2 .* S)
@parameter struct CacheSweepSolver <: AbstractCacheTestParameters
  iterations::Int = 1
  lambda::Float64 = 0.1
end
function (p::CacheSweepSolver)(::Type{<:AbstractCacheTestAlgo}, op, u)
  tick!(:sweepsolver)
  return p.lambda * p.iterations * op[1] + u
end
@reconstruction struct CacheSweepAlgo{M, S} <: AbstractCacheTestAlgo
  model::M
  solver::S
end
function AIR.perform(algo::CacheSweepAlgo, u)
  S = algo.model(CacheSweepAlgo)
  op = @cached :shared maxsize=2 sweep_prepare(S)
  return algo.solver(CacheSweepAlgo, op, u)
end

# Concurrency
slow_work(n) = (tick!(:slow); sleep(0.2); [n])
struct CacheFlakyError <: Exception end
const CACHE_FLAKY_GATE = Ref(Base.Event())
function flaky_work(n)
  k = tick!(:flaky)
  if k == 1
    wait(CACHE_FLAKY_GATE[])
    throw(CacheFlakyError())
  end
  return [n]
end
fail_once(n) = tick!(:failonce) == 1 ? throw(CacheFlakyError()) : [n]

# Size and LRU order
const CACHE_LRU_STORE = Ref{Any}(nothing)
const CACHE_LRU_SEEN = Int[]
function lru_work(n)
  tick!(:lru)
  push!(CACHE_LRU_SEEN, nentries(CACHE_LRU_STORE[], :lru_work))
  return [n]
end
size_work(n) = (tick!(:size); [n])
# Records the largest number of results the cache `peak_work` held while computing
const CACHE_PEAK = Ref(0)
const CACHE_PEAK_LOCK = ReentrantLock()
function peak_work(n)
  tick!(:peak)
  seen = nentries(CACHE_LRU_STORE[], :peak_work)
  lock(() -> (CACHE_PEAK[] = max(CACHE_PEAK[], seen)), CACHE_PEAK_LOCK)
  sleep(0.05)
  return [n]
end
# A source that changes, like a file
const CACHE_SOURCE = Ref(1.0)
load_source(n) = (tick!(:loadsource); fill(CACHE_SOURCE[], CACHE_BIG))
algo_size_work(n) = (tick!(:algosize); [n])
empty_a(n) = (tick!(:emptya); [n])
empty_b(n) = (tick!(:emptyb); [n])
empty_c(n) = (tick!(:emptyc); [n])
info_work(n) = (tick!(:info); fill(n, 10_000))
debug_work(n) = (tick!(:debug); n)

# Regressions

# A key that leaves out an argument the result passes on
key_pass(n, A) = (tick!(:keypass); A)
@parameter struct CachePassParams <: AbstractCacheTestParameters
  n::Int = 1
end
@cached :shared key=(p,) function (p::CachePassParams)(::Type{<:AbstractCacheTestAlgo}, S)
  tick!(:passstep)
  return (S, p.n)
end

# A computation that waits for a gate
const CACHE_GATE = Ref(Base.Event())
gated_big(n) = (tick!(:gatedbig); wait(CACHE_GATE[]); fill(Float64(n), CACHE_BIG))

# Nested algorithms that compute results in initstate
const CACHE_PREPARE_LOG = Symbol[]
prep_inner_work(n) = (tick!(:prepinner); [n])
@reconstruction struct CachePrepInnerAlgo <: AbstractCacheTestAlgo
  n::Int = 1
end
function AIR.initstate(::Type{<:CachePrepInnerAlgo}, fields::NamedTuple)
  push!(CACHE_PREPARE_LOG, :inner)
  @cached :algorithm prep_inner_work(fields.n)
  return (;)
end
AIR.perform(algo::CachePrepInnerAlgo, x) = (@cached :algorithm prep_inner_work(algo.n))[1] + x
@reconstruction struct CachePrepOuterAlgo{I} <: AbstractCacheTestAlgo
  inner::I
end
function AIR.initstate(::Type{<:CachePrepOuterAlgo}, fields::NamedTuple)
  push!(CACHE_PREPARE_LOG, :outer)
  # The same call as the inner algorithm, in the :algorithm store of the outer one
  @cached :algorithm prep_inner_work(fields.inner.n)
  return (;)
end
AIR.perform(algo::CachePrepOuterAlgo, x) = reconstruct(algo.inner, x) + 1

@testset "Caching" begin

  @testset "Exports" begin
    for name in (Symbol("@cached"), :cachesize!, :emptycaches!, :cacheinfo, :byidentity, :bycontents, :AbstractModality)
      @test isdefined(Base, :isexported) ? Base.isexported(AIR, name) : name in names(AIR)
    end
    if isdefined(Base, :ispublic)
      @test Base.ispublic(AIR, :cachekey)
      @test Base.ispublic(AIR, :modality)
    end
    @test isabstracttype(AbstractModality)
    @test AIR.modality(CacheProbeAlgo) === nothing
    @test AIR.modality(CacheModalityAlgo) === CacheTestModality()
  end

  @testset "Steps" begin
    reset_ticks!()
    plan, algo = planned()
    p = CacheLongParams()
    @test inrun(algo, () -> p(CacheProbeAlgo, 3)) == 6
    @test inrun(algo, () -> p(CacheProbeAlgo, 3)) == 6
    @test ticks(:long) == 1
    # A default argument given explicitly gives the same inputs
    @test inrun(algo, () -> p(CacheProbeAlgo, 3, 1)) == 6
    @test ticks(:long) == 1
    @test inrun(algo, () -> p(CacheProbeAlgo, 3, 2)) == 12
    @test ticks(:long) == 2
    # Keyword arguments
    @test inrun(algo, () -> p(CacheProbeAlgo, 3; scale = 2)) == 12
    @test ticks(:long) == 3
    @test inrun(algo, () -> p(CacheProbeAlgo, 3; scale = 2)) == 12
    @test inrun(algo, () -> p(CacheProbeAlgo, 3; scale = 1)) == 6
    @test ticks(:long) == 3
    # Early return
    @test inrun(algo, () -> p(CacheProbeAlgo, -5)) == -1
    @test inrun(algo, () -> p(CacheProbeAlgo, -5)) == -1
    @test ticks(:long) == 4
    # Called with the instance, forwarded to the type
    @test reconstruct(algo, a -> p(a, 3)) == 6
    # The key holds the algorithm type without type parameters
    @test inrun(algo, () -> p(CacheProbeAlgo{Nothing, Nothing}, 3)) == 6
    @test ticks(:long) == 4
    # Another algorithm type
    @test inrun(algo, () -> p(CacheOtherAlgo, 3)) == 6
    @test ticks(:long) == 5
    # Equal parameters share results, other values do not
    @test inrun(algo, () -> CacheLongParams(factor = 2)(CacheProbeAlgo, 3)) == 6
    @test ticks(:long) == 5
    @test inrun(algo, () -> CacheLongParams(factor = 3)(CacheProbeAlgo, 3)) == 9
    @test ticks(:long) == 6

    # Short form
    q = CacheShortParams()
    @test inrun(algo, () -> q(CacheProbeAlgo, 1)) == 2
    @test inrun(algo, () -> q(CacheProbeAlgo, 1)) == 2
    @test inrun(algo, () -> q(CacheProbeAlgo, 2)) == 3
    @test ticks(:short) == 2

    # Type parameters and where clause
    g = CacheGenericParams(scale = 2.0f0)
    @test g isa CacheGenericParams{Float32}
    r1 = inrun(algo, () -> g(CacheProbeAlgo, [1, 2]))
    @test r1 == Float32[2, 4]
    @test r1 isa Vector{Float32}
    r2 = inrun(algo, () -> g(CacheProbeAlgo, [1, 2]))
    @test r2 === r1 # results are not copied
    @test ticks(:generic) == 1
    @test inrun(algo, () -> CacheGenericParams(scale = 2.0)(CacheProbeAlgo, [1, 2])) isa Vector{Float64}
    @test ticks(:generic) == 2

    # A step that takes the instance
    s = CacheInstanceParams(offset = 1)
    @test reconstruct(algo, a -> s(a, 1)) == 2
    @test reconstruct(algo, a -> s(a, 1)) == 2
    @test ticks(:instance) == 1

    # Default names: the parameter type name without type parameters
    @test cacheentry(plan, :CacheLongParams) !== nothing
    @test cacheentry(plan, :CacheLongParams).scope === :shared
    @test cacheentry(plan, :CacheShortParams) !== nothing
    @test cacheentry(algo, :CacheGenericParams) !== nothing
    @test cacheentry(algo, :CacheGenericParams).scope === :algorithm
    @test cacheentry(algo, :CacheInstanceParams) !== nothing
    @test cacheentry(algo, :CacheInstanceParams).scope === :algorithm
    # Option name
    n = CacheNamedParams(n = 2)
    @test inrun(algo, () -> n(CacheProbeAlgo, 2)) == 4
    @test inrun(algo, () -> n(CacheProbeAlgo, 2)) == 4
    @test ticks(:named) == 1
    @test cacheentry(plan, :renamed_step) !== nothing
    @test cacheentry(plan, :CacheNamedParams) === nothing

    # Option maxsize
    @test cacheentry(plan, :CacheLongParams).maxsize == 10
    @test cacheentry(algo, :CacheGenericParams).maxsize == 4
    @test cacheentry(algo, :CacheInstanceParams).maxsize == 1
  end

  @testset "Calls" begin
    reset_ticks!()
    plan, algo = planned()
    @test inrun(algo, () -> @cached :shared cache_call(2)) == 2
    @test inrun(algo, () -> @cached :shared cache_call(2)) == 2
    @test ticks(:call) == 1
    # Keyword arguments are part of the key
    @test inrun(algo, () -> @cached :shared cache_call(2; scale = 3)) == 6
    @test ticks(:call) == 2
    @test inrun(algo, () -> @cached :shared cache_call(2; scale = 3)) == 6
    @test ticks(:call) == 2
    scale = 4
    @test inrun(algo, () -> @cached :shared cache_call(2; scale)) == 8
    @test inrun(algo, () -> @cached :shared cache_call(2; scale)) == 8
    @test ticks(:call) == 3
    @test inrun(algo, () -> @cached :shared cache_call(2, 5; scale = 2)) == 20
    @test ticks(:call) == 4
    # Argument expressions
    p = CacheLongParams(factor = 7)
    @test inrun(algo, () -> @cached :shared cache_call(p.factor)) == 7
    @test inrun(algo, () -> @cached :shared cache_call(p.factor)) == 7
    @test ticks(:call) == 5
    # Default name: the function name
    @test cacheentry(plan, :cache_call) !== nothing
    @test cacheentry(plan, :cache_call).scope === :shared

    # Scope :algorithm
    @test inrun(algo, () -> @cached :algorithm name=:call_algo cache_call(3)) == 3
    @test inrun(algo, () -> @cached :algorithm name=:call_algo cache_call(3)) == 3
    @test ticks(:call) == 6
    @test cacheentry(algo, :call_algo).scope === :algorithm

    # Options in any order
    big = zeros(2^18)
    @test inrun(algo, () -> @cached :shared name=:opts1 maxsize=2 key=(1,) cache_call(1, length(big))) == 2^18
    @test inrun(algo, () -> @cached :shared key=(1,) maxsize=2 name=:opts1 cache_call(1, length(big))) == 2^18
    @test ticks(:call) == 7
    @test cacheentry(plan, :opts1).maxsize == 2
    @test inrun(algo, () -> @cached :shared maxsize=3 name=:opts2 cache_call(1)) == 1
    @test cacheentry(plan, :opts2).maxsize == 3

    # Default maxsize is 1
    reset_ticks!()
    for x in (1, 2, 1)
      inrun(algo, () -> @cached :shared name=:default_size cache_call(x))
    end
    @test ticks(:call) == 3
    @test cacheentry(plan, :default_size).maxsize == 1
    @test nentries(plan, :default_size) == 1
  end

  @testset "Errors at macro expansion" begin
    # :shared on a step that takes the instance
    err = expansion_error(:(@cached :shared function (p::CacheInstanceParams)(algo::CacheProbeAlgo, x, y)
      return x
    end))
    @test err !== nothing
    @test occursin(":shared", errmessage(err))
    err = expansion_error(:(@cached :shared (p::CacheInstanceParams)(algo::CacheProbeAlgo, x, y) = x))
    @test err !== nothing
    # Scopes are :shared and :algorithm
    @test expansion_error(:(@cached :everywhere cache_call(1))) !== nothing
    # No form for blocks
    @test expansion_error(:(@cached :shared begin
      cache_call(1)
    end)) !== nothing
  end

  @testset "Scopes and stores" begin

    @testset "Copies of a plan share" begin
      reset_ticks!()
      plan, algo = planned()
      p = CacheShortParams(offset = 5)
      @test inrun(algo, () -> p(CacheProbeAlgo, 1)) == 6
      plan2 = copy(plan)
      algo2 = build(plan2)
      @test inrun(algo2, () -> p(CacheProbeAlgo, 1)) == 6
      @test ticks(:short) == 1
      @test nentries(plan2, :CacheShortParams) == 1
      @test nentries(plan, :CacheShortParams) == 1
      # The store is not a property
      @test Set(propertynames(plan)) == Set([:a, :b])
    end

    @testset "Algorithms from one plan share :shared but not :algorithm" begin
      reset_ticks!()
      plan, a1 = planned()
      a2 = build(plan)
      for algo in (a1, a2)
        inrun(algo, () -> @cached :shared name=:shared_plan cache_call(1))
        inrun(algo, () -> @cached :algorithm name=:own_algo cache_call(2))
      end
      @test ticks(:call) == 3
      @test nentries(plan, :shared_plan) == 1
      @test nentries(a1, :own_algo) == 1
      @test nentries(a2, :own_algo) == 1
      # Steps too
      g = CacheGenericParams(scale = 1.0)
      inrun(a1, () -> g(CacheProbeAlgo, [1.0]))
      inrun(a2, () -> g(CacheProbeAlgo, [1.0]))
      inrun(a1, () -> g(CacheProbeAlgo, [1.0]))
      @test ticks(:generic) == 2
    end

    @testset "An algorithm built without a plan" begin
      reset_ticks!()
      algo = CacheProbeAlgo()
      inrun(algo, () -> @cached :shared name=:noplan cache_call(1))
      inrun(algo, () -> @cached :shared name=:noplan cache_call(1))
      @test ticks(:call) == 1
      @test nentries(algo, :noplan) == 1
      # Another one does not share
      other = CacheProbeAlgo()
      inrun(other, () -> @cached :shared name=:noplan cache_call(1))
      @test ticks(:call) == 2
      # Nor does an algorithm built from a plan of it
      built = build(toPlan(algo))
      inrun(built, () -> @cached :shared name=:noplan cache_call(1))
      @test ticks(:call) == 3
    end

    @testset "Outside of a run nothing is cached" begin
      reset_ticks!()
      plan, algo = planned()
      p = CacheShortParams(offset = 9)
      @test p(CacheProbeAlgo, 1) == 10
      @test p(CacheProbeAlgo, 1) == 10
      @test ticks(:short) == 2
      @test (@cached :shared cache_call(1)) == 1
      @test (@cached :shared cache_call(1)) == 1
      @test ticks(:call) == 2
      # perform called directly is no run
      AIR.perform(algo, _ -> p(CacheProbeAlgo, 1))
      AIR.perform(algo, _ -> p(CacheProbeAlgo, 1))
      @test ticks(:short) == 4
      @test nentries(plan, :CacheShortParams) == 0
      @test nentries(algo, :CacheShortParams) == 0
      # After runs, outside again
      inrun(algo, () -> p(CacheProbeAlgo, 1))
      @test ticks(:short) == 5
      p(CacheProbeAlgo, 1)
      @test ticks(:short) == 6
    end

    @testset "initstate caches" begin
      reset_ticks!()
      plan = RecoPlan(CachePrepAlgo; model = CachePrepModel(n = 3))
      algo = build(plan)
      @test ticks(:prepmodel) == 1
      @test ticks(:prepextra) == 1
      @test algo.values == [1, 2, 3]
      @test reconstruct(algo, 1) == 6 + 3 + 1
      @test ticks(:prepmodel) == 1
      @test ticks(:prepextra) == 1
      # A second algorithm of the plan: :shared is shared, :algorithm is not
      algo2 = build(plan)
      @test ticks(:prepmodel) == 1
      @test ticks(:prepextra) == 2
      @test reconstruct(algo2, 1) == 10
      @test ticks(:prepextra) == 2
      # Constructed directly, with stores of its own
      algo3 = CachePrepAlgo()
      @test ticks(:prepmodel) == 2
      @test ticks(:prepextra) == 3
      @test reconstruct(algo3, 1) == 10
      @test ticks(:prepmodel) == 2
      @test ticks(:prepextra) == 3
    end

    @testset "Nested algorithms run with their own stores" begin
      reset_ticks!()
      plan = toPlan(CacheOuterAlgo(inner = CacheInnerAlgo(n = 2)))
      outer = build(plan)
      @test reconstruct(outer, 3) == 7
      @test reconstruct(outer, 3) == 7
      @test ticks(:innerwork) == 1
      @test nentries(outer.inner, :inner_work) == 1
      @test nentries(outer, :inner_work) == 0
      @test reconstruct(outer.inner, 3) == 6
      @test ticks(:innerwork) == 1

      # Constructed directly
      outer2 = CacheOuterAlgo(inner = CacheInnerAlgo(n = 2))
      reconstruct(outer2, 3)
      reconstruct(outer2, 3)
      @test ticks(:innerwork) == 2
      @test nentries(outer2.inner, :inner_work) == 1
      @test nentries(outer2, :inner_work) == 0
      @test reconstruct(outer2.inner, 3) == 6
      @test ticks(:innerwork) == 2
    end

    @testset "Subplans use the store of the root plan" begin
      reset_ticks!()
      plan = toPlan(CacheOuterAlgo(inner = CachePlanInnerAlgo(n = 2)))
      inner = build(plan.inner)
      @test reconstruct(inner, 3) == 6
      outer = build(plan)
      @test reconstruct(outer, 3) == 7
      @test ticks(:innerplanwork) == 1
      @test nentries(plan, :inner_plan_work) == 1
    end

    @testset "Tasks spawned in a run share" begin
      reset_ticks!()
      plan, algo = planned()
      status, result = run_with_timeout(() -> inrun(algo, () -> begin
        a = @cached :shared spawn_work(1)
        b = fetch(Threads.@spawn @cached :shared spawn_work(1))
        c = fetch(@async @cached :shared spawn_work(1))
        (a, b, c)
      end))
      @test status === :ok
      @test ticks(:spawnwork) == 1
      @test result[2] === result[1]
      @test result[3] === result[1]
    end

    @testset "The same parameter type at two positions shares its cache" begin
      reset_ticks!()
      plan, algo = planned(a = CacheShortParams(offset = 3), b = CacheShortParams(offset = 3))
      @test reconstruct(algo, a -> (a.a(CacheProbeAlgo, 1), a.b(CacheProbeAlgo, 1))) == (4, 4)
      @test ticks(:short) == 1
      @test length(filter(e -> e.name === :CacheShortParams, cacheentries(plan))) == 1
    end
  end

  @testset "Keys" begin

    @testset "Values" begin
      reset_ticks!()
      plan, algo = planned()
      vals = Any[1, 2.5, "a", :a, Float64, Float32, nothing, missing, sin, cos, NaN, (1, "a"), (a = 1, b = :x),
                   (b = 1, a = :x), CacheValue(1, [1.0, 2.0])]
      for v in vals
        @test computes(algo, v) == 1
        @test computes(algo, v) == 0
        @test computes(algo, deepcopy(v)) == 0
      end
      @test computes(algo, CacheValue(1, [1.0, 3.0])) == 1

      # Numbers carry their type
      @test computes(algo, 7) == 1
      @test computes(algo, 7.0) == 1
      @test computes(algo, Int32(7)) == 1
      @test computes(algo, 7 // 1) == 1
      @test computes(algo, 7) == 0
      @test computes(algo, (7,)) == 1
      @test computes(algo, (7.0,)) == 1
      @test computes(algo, Any[7]) == 1
      @test computes(algo, Any[7.0]) == 1
      @test computes(algo, 0.0) == 1
      @test computes(algo, -0.0) == 1

      # Parameters, also mutable ones
      @test computes(algo, CacheLongParams(factor = 11)) == 1
      @test computes(algo, CacheLongParams(factor = 11)) == 0
      m = CacheMutableParams(v = 1)
      @test computes(algo, m) == 1
      @test computes(algo, CacheMutableParams(v = 1)) == 0
      m.v = 2
      @test computes(algo, m) == 1

      # Algorithms by their visible fields
      @test computes(algo, CacheInnerAlgo(n = 5)) == 1
      @test computes(algo, CacheInnerAlgo(n = 5)) == 0
      @test computes(algo, CacheInnerAlgo(n = 6)) == 1

      # Closures by type and captured values
      @test computes(algo, make_adder(1)) == 1
      @test computes(algo, make_adder(1)) == 0
      @test computes(algo, make_adder(2)) == 1
    end

    @testset "Arrays" begin
      reset_ticks!()
      plan, algo = planned()
      A = [1, 2, 3]
      @test computes(algo, A) == 1
      @test computes(algo, copy(A)) == 0
      A[2] = 5
      @test computes(algo, A) == 1
      # Size and element type are part of the entry
      @test computes(algo, reshape(collect(1:6), 2, 3)) == 1
      @test computes(algo, reshape(collect(1:6), 3, 2)) == 1
      @test computes(algo, Int64[0, 0]) == 1
      @test computes(algo, Float64[0, 0]) == 1
      # The 1 MiB boundary
      @test computes(algo, zeros(UInt8, 2^20)) == 1
      @test computes(algo, zeros(UInt8, 2^20)) == 0
      err = thrown(() -> computes(algo, zeros(UInt8, 2^20 + 1)))
      @test err isa ArgumentError
      # Small arrays of other elements
      @test computes(algo, ["a", "b"]) == 1
      @test computes(algo, ["a", "b"]) == 0
      @test computes(algo, ["a", "c"]) == 1
      @test computes(algo, Any[1, "x", (2, 3)]) == 1
      @test computes(algo, Any[1, "x", (2, 3)]) == 0
      nested = [[1, 2], [3]]
      @test computes(algo, nested) == 1
      @test computes(algo, deepcopy(nested)) == 0
      nested[1][1] = 7
      @test computes(algo, nested) == 1
      # Their elements go through the same rules
      @test thrown(() -> computes(algo, Any[CacheOpaque(1)])) isa ArgumentError
      @test thrown(() -> computes(algo, Any[zeros(2^18)])) isa ArgumentError
      # Larger arrays of other elements
      @test thrown(() -> computes(algo, fill("a", 2^17 + 1))) isa ArgumentError
      # Struct fields and closures go through the same rules
      @test thrown(() -> computes(algo, CacheValue(1, zeros(2^18)))) isa ArgumentError
      @test thrown(() -> computes(algo, make_big_closure())) isa ArgumentError
      @test thrown(() -> computes(algo, CacheWrapper(CacheOpaque(1)))) isa ArgumentError
      @test thrown(() -> computes(algo, (1, CacheOpaque(1)))) isa ArgumentError
      # The algorithm keeps working
      @test computes(algo, 12345) == 1
    end

    @testset "Errors name the cache and the argument" begin
      reset_ticks!()
      plan, algo = planned()
      # Large arrays
      bigarg = zeros(UInt8, 2^20 + 1)
      err = thrown(() -> inrun(algo, () -> @cached :shared key_any(bigarg)))
      @test err isa ArgumentError
      msg = errmessage(err)
      @test occursin("key_any", msg)
      @test occursin("bigarg", msg)
      for word in ("key", "cachekey", "byidentity", "bycontents")
        @test occursin(word, msg)
      end
      p = CacheArgParams()
      err = thrown(() -> inrun(algo, () -> p(CacheProbeAlgo, bigarg)))
      @test err isa ArgumentError
      msg = errmessage(err)
      @test occursin("CacheArgParams", msg)
      @test occursin("data", msg)
      # Mutable values
      opaquearg = CacheOpaque(1)
      err = thrown(() -> inrun(algo, () -> @cached :shared key_any(opaquearg)))
      @test err isa ArgumentError
      msg = errmessage(err)
      @test occursin("key_any", msg)
      @test occursin("opaquearg", msg)
      @test occursin("CacheOpaque", msg)
      @test occursin("cachekey", msg)
      @test occursin("key", msg)
      err = thrown(() -> inrun(algo, () -> p(CacheProbeAlgo, opaquearg)))
      @test err isa ArgumentError
      msg = errmessage(err)
      @test occursin("CacheArgParams", msg)
      @test occursin("data", msg)
      @test occursin("CacheOpaque", msg)
      # Other mutable values
      for v in (Dict(1 => 2), Ref(1), Base.Event())
        @test thrown(() -> computes(algo, v)) isa ArgumentError
      end
      # Nothing was computed and nothing stored
      @test ticks(:keyany) == 0
      @test ticks(:argstep) == 0
    end

    @testset "Option key" begin
      reset_ticks!()
      plan, algo = planned()
      big1 = zeros(2^18)
      big2 = ones(2^18)
      n = 1
      @test inrun(algo, () -> @cached :shared key=(n,) cache_call(n, length(big1))) == 2^18
      @test inrun(algo, () -> @cached :shared key=(n,) cache_call(n, length(big2))) == 2^18
      @test ticks(:call) == 1
      # Its entries go through the same rules
      @test thrown(() -> inrun(algo, () -> @cached :shared key=(big1,) cache_call(n))) isa ArgumentError
      # Steps: the key ignores S
      p = CacheKeyParams(n = 2)
      @test inrun(algo, () -> p(CacheProbeAlgo, [1, 2], big1)) == 6 + 2^18
      @test inrun(algo, () -> p(CacheProbeAlgo, [1, 2], big2)) == 6 + 2^18
      @test ticks(:keystep) == 1
      @test inrun(algo, () -> p(CacheProbeAlgo, [1, 3], big2)) == 8 + 2^18
      @test ticks(:keystep) == 2
      @test inrun(algo, () -> CacheKeyParams(n = 3)(CacheProbeAlgo, [1, 3], big2)) == 12 + 2^18
      @test ticks(:keystep) == 3
    end

    @testset "byidentity and bycontents" begin
      reset_ticks!()
      plan, algo = planned()
      A = zeros(2^18)
      byid(x) = inrun(algo, () -> @cached :shared name=:byid maxsize=4 key=(byidentity(x),) cache_call(1, x[1] + 1))
      @test byid(A) == 1
      A[1] = 5 # promised not to happen: the result is reused
      @test byid(A) == 1
      @test ticks(:call) == 1
      @test byid(copy(A)) == 6
      @test ticks(:call) == 2
      # On mutable values
      o = CacheOpaque(1)
      @test inrun(algo, () -> @cached :shared name=:byid_opaque key=(byidentity(o),) cache_call(o.v)) == 1
      @test inrun(algo, () -> @cached :shared name=:byid_opaque key=(byidentity(o),) cache_call(o.v)) == 1
      @test ticks(:call) == 3

      function bycont(x)
        v = first(Array(x)) + 1
        return inrun(algo, () -> @cached :shared name=:bycont maxsize=4 key=(bycontents(x),) cache_call(1, v))
      end
      B = zeros(2^18)
      @test bycont(B) == 1
      @test bycont(copy(B)) == 1
      @test ticks(:call) == 4
      B[end] = 1
      @test bycont(B) == 1
      @test ticks(:call) == 5

      # Arrays that are not Array
      D = CacheDeviceArray(fill(2.0, 2^18))
      @test bycont(D) == 3
      @test ticks(:call) == 6
      @test bycont(CacheDeviceArray(fill(2.0, 2^18))) == 3
      @test ticks(:call) == 6
      D[17] = 3
      @test bycont(D) == 3
      @test ticks(:call) == 7

      # Wrapped directly in a call: the function receives the array itself
      C = fill(2.0, 2^18)
      n = ticks(:keyany)
      @test inrun(algo, () -> @cached :shared name=:wrapped_id key_any(byidentity(C))) === C
      @test inrun(algo, () -> @cached :shared name=:wrapped_id key_any(byidentity(C))) === C
      @test inrun(algo, () -> @cached :shared name=:wrapped_cont key_any(bycontents(C))) === C
      @test inrun(algo, () -> @cached :shared name=:wrapped_cont key_any(bycontents(copy(C)))) === C
      @test ticks(:keyany) == n + 2

      @test CACHE_JLARRAYS !== nothing # a test dependency
      if CACHE_JLARRAYS !== nothing
        host = fill(4.0f0, 2^19)
        @test bycont(CACHE_JLARRAYS.JLArray(host)) == 5
        @test bycont(CACHE_JLARRAYS.JLArray(copy(host))) == 5
        @test ticks(:call) == 8
        host[end] = 1
        @test bycont(CACHE_JLARRAYS.JLArray(host)) == 5
        @test ticks(:call) == 9
      end
    end

    @testset "A changed element of a large array passed with bycontents" begin
      reset_ticks!()
      plan, algo = planned()
      A = zeros(Float32, 4096, 4096)
      total(x) = inrun(algo, () -> @cached :shared name=:total key=(bycontents(x),) key_any(sum(x)))
      @test total(A) == 0
      @test total(A) == 0
      @test ticks(:keyany) == 1
      A[2000, 3000] = 1
      @test total(A) == 1
      @test ticks(:keyany) == 2
    end

    @testset "cachekey" begin
      reset_ticks!()
      plan, algo = planned()
      # cachekey(x) replaces the defaults
      @test computes(algo, CacheLabeled("x", zeros(2^18))) == 1
      @test computes(algo, CacheLabeled("x", ones(2^18))) == 0
      @test computes(algo, CacheLabeled("y", ones(2^18))) == 1
      # A file-like source: path and digest of the data
      f = CacheFileLike("sm.mdf", zeros(2^18))
      @test computes(algo, f) == 1
      @test computes(algo, CacheFileLike("sm.mdf", zeros(2^18))) == 0
      f.data[1] = 1
      @test computes(algo, f) == 1
      @test computes(algo, CacheFileLike("other.mdf", zeros(2^18))) == 1

      # Without a modality, cachekey(x)
      run_handle(algo, h) = inrun(algo, () -> @cached :shared maxsize=10 handle_work(h))
      @test run_handle(algo, CacheHandle(1, 1)) == 1
      @test run_handle(algo, CacheHandle(1, 1)) == 1
      @test run_handle(algo, CacheHandle(1, 2)) == 1
      @test ticks(:handle) == 2

      # With the modality of the algorithm, cachekey(modality, x)
      reset_ticks!()
      mplan = RecoPlan(CacheModalityAlgo; label = 0)
      malgo = build(mplan)
      @test run_handle(malgo, CacheHandle(1, 1)) == 1
      @test run_handle(malgo, CacheHandle(1, 2)) == 1
      @test ticks(:handle) == 1
      @test run_handle(malgo, CacheHandle(2, 2)) == 2
      @test ticks(:handle) == 2
      # A nested run uses the modality and the stores of the innermost algorithm
      reset_ticks!()
      outer = CacheProbeOuterAlgo(inner = CacheModalityAlgo()) # isolated: :shared uses the algorithm store
      @test run_handle(outer, CacheHandle(1, 1)) == 1
      @test run_handle(outer, CacheHandle(1, 2)) == 1
      @test ticks(:handle) == 1
      @test nentries(outer.inner, :handle_work) == 1
      @test nentries(outer, :handle_work) == 0
      outer = CacheModalityOuterAlgo(inner = CacheProbeAlgo())
      @test run_handle(outer, CacheHandle(1, 1)) == 1
      @test run_handle(outer, CacheHandle(1, 2)) == 1
      @test ticks(:handle) == 3
      @test nentries(outer.inner, :handle_work) == 2
      @test nentries(outer, :handle_work) == 0

      reset_ticks!()
      # Falls back to cachekey(x)
      @test run_handle(malgo, CacheFallbackHandle(5)) == 5
      @test run_handle(malgo, CacheFallbackHandle(5)) == 5
      @test ticks(:handle) == 1
      # and to the defaults
      @test computes(malgo, [1, 2]) == 1
      @test computes(malgo, [1, 2]) == 0
      @test thrown(() -> computes(malgo, CacheOpaque(1))) isa ArgumentError
    end
  end

  @testset "Origins" begin

    @testset "A result passed on is not read" begin
      reset_ticks!()
      Threads.atomic_xchg!(CACHE_POISON_READS, 0)
      plan, a1 = planned()
      a2 = build(plan)
      @test inrun(a1, () -> (@cached :shared use_poison(@cached :shared make_poison(3)))) == 3
      @test inrun(a2, () -> (@cached :shared use_poison(@cached :shared make_poison(3)))) == 3
      @test ticks(:makepoison) == 1
      @test ticks(:usepoison) == 1
      @test CACHE_POISON_READS[] == 0
      # Without an origin its contents are read
      @test thrown(() -> inrun(a1, () -> @cached :shared use_poison(CachePoisonArray(3)))) !== nothing
      @test ticks(:usepoison) == 1

      # A large array
      @test inrun(a1, () -> @cached :shared use_big(@cached :shared make_big(2))) == 2 * CACHE_BIG
      @test inrun(a2, () -> @cached :shared use_big(@cached :shared make_big(2))) == 2 * CACHE_BIG
      @test ticks(:makebig) == 1
      @test ticks(:usebig) == 1
      # Steps too
      p = CacheArgParams()
      @test inrun(a1, () -> p(CacheProbeAlgo, @cached :shared make_big(2))) == CACHE_BIG
      @test ticks(:argstep) == 1
    end

    @testset "Arrays inside tuples and structs" begin
      reset_ticks!()
      plan, algo = planned()
      @test inrun(algo, () -> begin
        S, n = @cached :shared make_pair(1)
        @cached :shared use_big(S)
      end) == CACHE_BIG
      @test inrun(algo, () -> begin
        h = @cached :shared make_holder(2)
        (@cached :shared name=:use_field use_big(h.S)) + (@cached :shared use_holder(h))
      end) == 4 * CACHE_BIG
      @test inrun(algo, () -> begin
        r = @cached :shared make_nested(3)
        @cached :shared name=:use_nested use_big(r[1].S)
      end) == 3 * CACHE_BIG
      # Twice: all found
      inrun(algo, () -> begin
        S, n = @cached :shared make_pair(1)
        @cached :shared use_big(S)
      end)
      @test ticks(:makepair) == 1
      @test ticks(:makeholder) == 1
      @test ticks(:makenested) == 1
      @test ticks(:usebig) == 4
    end

    @testset "Arrays in immutable wrappers" begin
      reset_ticks!()
      plan, algo = planned()
      for _ in 1:2
        @test inrun(algo, () -> @cached :shared use_big(@cached :shared make_wrapped(2))) == 2 * CACHE_BIG
      end
      @test ticks(:makewrapped) == 1
      @test ticks(:usebig) == 1
    end

    @testset "A copy has no origin" begin
      reset_ticks!()
      plan, algo = planned()
      err = thrown(() -> inrun(algo, () -> @cached :shared use_big(copy(@cached :shared make_big(4)))))
      @test err isa ArgumentError
      @test thrown(() -> inrun(algo, () -> @cached :shared use_big((@cached :shared make_big(4)) .+ 1))) isa ArgumentError
      @test ticks(:usebig) == 0
    end

    @testset "Origins up to depth 3" begin
      reset_ticks!()
      plan, algo = planned()
      depth3() = inrun(algo, () -> @cached :shared use_big((@cached :shared maxsize=2 make_depth3(1))[1][1][1]))
      depth4() = inrun(algo, () -> @cached :shared use_big((@cached :shared maxsize=2 make_depth4(1))[1][1][1][1]))
      @test depth3() == CACHE_BIG
      err = thrown(depth4)
      @test err isa ArgumentError
      @test ticks(:makedepth) == 2
      @test ticks(:usebig) == 1
    end

    @testset "Arrays passed through get no origin" begin
      reset_ticks!()
      plan, algo = planned()
      for (k, f) in enumerate((pass_through, pass_through_tuple))
        A = [1, 2, 3, k]
        result = inrun(algo, () -> @cached :shared name=:pass maxsize=4 f(A))
        @test (result isa Tuple ? result[1] : result) === A
        @test computes(algo, A) == 1
        A[1] = 9 # its key entry is its contents, not the key of the result it was passed through
        @test computes(algo, A) == 1
      end
      # An array with an origin keeps it
      status = inrun(algo, () -> begin
        S = @cached :shared make_big(3)
        T = @cached :shared pass_through(S)
        T === S && (@cached :shared use_big(T)) == 3 * CACHE_BIG
      end)
      @test status
    end

    @testset "Emptying a cache gives recomputed arrays new origins" begin
      reset_ticks!()
      plan, algo = planned()
      pipeline() = inrun(algo, () -> @cached :shared maxsize=4 use_big(@cached :shared make_big(8)))
      @test pipeline() == 8 * CACHE_BIG
      @test pipeline() == 8 * CACHE_BIG
      @test (ticks(:makebig), ticks(:usebig)) == (1, 1)
      empty!(plan, :make_big)
      @test nentries(plan, :use_big) == 1
      @test pipeline() == 8 * CACHE_BIG
      @test (ticks(:makebig), ticks(:usebig)) == (2, 2)
      @test pipeline() == 8 * CACHE_BIG
      @test (ticks(:makebig), ticks(:usebig)) == (2, 2)
    end

    @testset "Origins do not keep arrays alive" begin
      reset_ticks!()
      plan, algo = planned()
      wr = cache_weak_result(algo)
      @test nentries(plan, :make_big) == 1
      emptycaches!(plan)
      for _ in 1:5
        GC.gc(true)
      end
      @test wr.value === nothing
      # The store keeps working
      @test inrun(algo, () -> @cached :shared use_big(@cached :shared make_big(7))) == 7 * CACHE_BIG
      @test ticks(:makebig) == 2
    end

    @testset ":algorithm origins only within the same algorithm" begin
      reset_ticks!()
      plan, a1 = planned()
      a2 = build(plan)
      S = inrun(a1, () -> @cached :algorithm make_big(5))
      @test inrun(a1, () -> @cached :algorithm use_big(S)) == 5 * CACHE_BIG
      @test ticks(:usebig) == 1
      @test thrown(() -> inrun(a2, () -> @cached :algorithm use_big(S))) isa ArgumentError
      @test thrown(() -> inrun(a2, () -> @cached :shared use_big2(S))) isa ArgumentError
      @test ticks(:usebig) == 1
      @test ticks(:usebig2) == 0

      # :shared origins are used by all algorithms of the plan
      T = inrun(a1, () -> @cached :shared make_big(6))
      @test inrun(a2, () -> @cached :shared use_big2(T)) == 6 * CACHE_BIG
      @test inrun(a1, () -> @cached :shared use_big2(T)) == 6 * CACHE_BIG
      @test ticks(:usebig2) == 1

      # Algorithms built from another plan have their own stores
      # :algorithm caches use :shared origins
      @test inrun(a1, () -> @cached :algorithm name=:use_plan_origin use_big2(T)) == 6 * CACHE_BIG
      @test ticks(:usebig2) == 2
      # :shared caches never use :algorithm origins, also within the same algorithm
      @test thrown(() -> inrun(a1, () -> @cached :shared name=:use_algo_origin use_big2(S))) isa ArgumentError
      @test ticks(:usebig2) == 2

      other = build(RecoPlan(CacheProbeAlgo))
      @test thrown(() -> inrun(other, () -> @cached :shared use_big2(T))) isa ArgumentError
    end
  end

  @testset "A sweep over a solver parameter computes the operator once" begin
    reset_ticks!()
    plan = toPlan(CacheSweepAlgo(model = CacheSweepModel(), solver = CacheSweepSolver()))
    lambdas = [0.1, 0.2, 0.5, 1.0, 2.0]
    results = map(lambdas) do lambda
      plan.solver.lambda = lambda
      return reconstruct(build(plan), 1.0)
    end
    @test results ≈ lambdas .* 12 .+ 1
    @test ticks(:sweepsolver) == 5
    @test ticks(:sweepmodel) == 1
    @test ticks(:sweepprepare) == 1
    info = cacheentry(plan, :CacheSweepModel)
    @test info.hits == 4
    @test info.misses == 1
    @test cacheentry(plan, :sweep_prepare).hits == 4

    # Another frequency selection computes again
    plan.model.freqs = [1, 2]
    @test reconstruct(build(plan), 1.0) ≈ 2.0 * 6 + 1
    @test ticks(:sweepmodel) == 2
    @test ticks(:sweepprepare) == 2
    # Back to the first: still cached (maxsize 2)
    plan.model.freqs = [1, 2, 3]
    @test reconstruct(build(plan), 1.0) ≈ 2.0 * 12 + 1
    @test ticks(:sweepmodel) == 2
    @test ticks(:sweepprepare) == 2
    # Another file computes again
    plan.model.file = "b.mdf"
    reconstruct(build(plan), 1.0)
    @test ticks(:sweepmodel) == 3
  end

  @testset "Concurrency" begin

    @testset "Tasks that need the same key compute once" begin
      reset_ticks!()
      plan, algo = planned()
      status, result = run_with_timeout(() -> inrun(algo, () -> begin
        tasks = [Threads.@spawn @cached :shared slow_work(1) for _ in 1:8]
        map(fetch, tasks)
      end); timeout = 30.0)
      @test status === :ok
      @test ticks(:slow) == 1
      status === :ok && @test all(r -> r === result[1], result)

      # Runs of two algorithms of one plan
      a1 = build(plan)
      a2 = build(plan)
      status, result = run_with_timeout(() -> begin
        t1 = Threads.@spawn inrun(a1, () -> @cached :shared slow_work(2))
        t2 = Threads.@spawn inrun(a2, () -> @cached :shared slow_work(2))
        (fetch(t1), fetch(t2))
      end; timeout = 30.0)
      @test status === :ok
      @test ticks(:slow) == 2
      status === :ok && @test result[1] === result[2]
    end

    @testset "A throwing computation stores nothing" begin
      reset_ticks!()
      plan, algo = planned()
      @test thrown(() -> inrun(algo, () -> @cached :shared fail_once(1))) isa CacheFlakyError
      @test nentries(plan, :fail_once) == 0
      @test inrun(algo, () -> @cached :shared fail_once(1)) == [1]
      @test inrun(algo, () -> @cached :shared fail_once(1)) == [1]
      @test ticks(:failonce) == 2
    end

    @testset "A waiting task computes itself after a throw" begin
      reset_ticks!()
      plan, algo = planned()
      CACHE_FLAKY_GATE[] = Base.Event()
      status, result = run_with_timeout(() -> inrun(algo, () -> begin
        t1 = Threads.@spawn try
          @cached :shared flaky_work(1)
        catch err
          root_exception(err)
        end
        wait_until(() -> ticks(:flaky) == 1) || return :not_started
        t2 = Threads.@spawn @cached :shared flaky_work(1)
        sleep(0.3)
        waited = !istaskdone(t2) && ticks(:flaky) == 1
        notify(CACHE_FLAKY_GATE[])
        (fetch(t1), fetch(t2), waited)
      end); timeout = 30.0)
      @test status === :ok
      if status === :ok && result isa Tuple
        @test result[1] isa CacheFlakyError
        @test result[2] == [1]
        @test result[3]
      end
      @test ticks(:flaky) == 2
      # The next call finds the result
      @test inrun(algo, () -> @cached :shared flaky_work(1)) == [1]
      @test ticks(:flaky) == 2
      notify(CACHE_FLAKY_GATE[])
    end
  end

  @testset "maxsize and least recently used order" begin
    reset_ticks!()
    empty!(CACHE_LRU_SEEN)
    plan, algo = planned()
    CACHE_LRU_STORE[] = plan
    lru(x) = inrun(algo, () -> @cached :shared maxsize=2 lru_work(x))
    status, _ = run_with_timeout(() -> begin
      lru(:a); lru(:b); lru(:a) # a is used last
      lru(:c)                   # drops b
      lru(:a)
      lru(:b)                   # drops c
      lru(:a)
      lru(:c)                   # drops b
    end; timeout = 30.0)
    @test status === :ok
    @test ticks(:lru) == 5
    # A full cache drops a result before it computes a new one
    @test CACHE_LRU_SEEN == [0, 1, 1, 1, 1]
    @test nentries(plan, :lru_work) == 2
    @test lru(:a) == [:a]
    @test lru(:c) == [:c]
    @test ticks(:lru) == 5
  end

  @testset "cachesize!" begin
    reset_ticks!()
    plan, algo = planned()
    sized(x) = inrun(algo, () -> @cached :shared maxsize=1 size_work(x))
    foreach(sized, 1:3)
    @test ticks(:size) == 3
    @test nentries(plan, :size_work) == 1
    cachesize!(plan, :size_work, 3)
    @test cacheentry(plan, :size_work).maxsize == 3
    foreach(sized, 1:3)
    @test ticks(:size) == 5
    @test nentries(plan, :size_work) == 3
    foreach(sized, 1:3)
    @test ticks(:size) == 5
    # Smaller
    cachesize!(plan, :size_work, 2)
    @test nentries(plan, :size_work) <= 2
    sized(1); sized(2)
    sized(4)
    @test nentries(plan, :size_work) == 2
    # 0 turns the cache off
    cachesize!(plan, :size_work, 0)
    @test nentries(plan, :size_work) == 0
    n = ticks(:size)
    sized(1); sized(1)
    @test ticks(:size) == n + 2
    @test nentries(plan, :size_work) == 0
    @test cacheentry(plan, :size_work).maxsize == 0
    # Copies of the plan share the store and its sizes
    @test cacheentry(copy(plan), :size_work).maxsize == 0

    # The algorithm store
    asized(x) = inrun(algo, () -> @cached :algorithm maxsize=1 algo_size_work(x))
    foreach(asized, 1:2)
    cachesize!(algo, :algo_size_work, 2)
    @test cacheentry(algo, :algo_size_work).maxsize == 2
    foreach(asized, 1:2)
    @test ticks(:algosize) == 3
    foreach(asized, 1:2)
    @test ticks(:algosize) == 3
    cachesize!(algo, :algo_size_work, 0)
    asized(1)
    @test ticks(:algosize) == 4
    @test nentries(algo, :algo_size_work) == 0
  end

  @testset "Least recently used store" begin
    # Tasks waiting for one key count as hits
    reset_ticks!()
    plan, algo = planned()
    status, _ = run_with_timeout(() -> inrun(algo, () -> begin
      map(fetch, [Threads.@spawn @cached :shared name=:waited slow_work(7) for _ in 1:6])
    end); timeout = 30.0)
    @test status === :ok
    @test ticks(:slow) == 1
    e = cacheentry(plan, :waited)
    @test (e.misses, e.hits, e.entries) == (1, 5, 1)

    # Concurrent misses of different keys never exceed maxsize
    reset_ticks!()
    plan, algo = planned()
    CACHE_LRU_STORE[] = plan
    CACHE_PEAK[] = 0
    status, result = run_with_timeout(() -> inrun(algo, () -> begin
      map(fetch, [Threads.@spawn @cached :shared maxsize=2 peak_work(n) for n in 1:6])
    end); timeout = 30.0)
    @test status === :ok
    status === :ok && @test result == [[n] for n in 1:6]
    @test ticks(:peak) == 6
    @test CACHE_PEAK[] <= 2
    @test nentries(plan, :peak_work) <= 2

    # A smaller size drops the least recently used results
    reset_ticks!()
    plan, algo = planned()
    sized(x) = inrun(algo, () -> @cached :shared maxsize=3 size_work(x))
    foreach(sized, 1:3)
    sized(1) # 2 is now the least recently used
    cachesize!(plan, :size_work, 2)
    @test nentries(plan, :size_work) == 2
    sized(1); sized(3)
    @test ticks(:size) == 3
    sized(2)
    @test ticks(:size) == 4
    # Off and on again
    cachesize!(plan, :size_work, 0)
    @test nentries(plan, :size_work) == 0
    sized(1); sized(1)
    @test ticks(:size) == 6
    cachesize!(plan, :size_work, 2)
    sized(1); sized(1)
    @test ticks(:size) == 7
    @test nentries(plan, :size_work) == 1
    @test cacheentry(plan, :size_work).maxsize == 2
    # A size set before the first declaration
    cachesize!(plan, :later, 4)
    inrun(algo, () -> @cached :shared name=:later maxsize=1 size_work(9))
    @test cacheentry(plan, :later).maxsize == 4
    # empty! resets the counts
    empty!(plan, :size_work)
    e = cacheentry(plan, :size_work)
    @test (e.entries, e.hits, e.misses) == (0, 0, 0)
  end

  @testset "emptycaches! of the plan store after the source changed" begin
    # An :algorithm cache keyed by the origin of a :shared result must not return a result of the old source
    reset_ticks!()
    plan, algo = planned()
    CACHE_SOURCE[] = 1.0
    pipeline() = inrun(algo, () -> @cached :algorithm name=:fromsource use_big(@cached :shared load_source(1)))
    @test pipeline() == CACHE_BIG
    @test pipeline() == CACHE_BIG
    @test (ticks(:loadsource), ticks(:usebig)) == (1, 1)
    CACHE_SOURCE[] = 2.0
    emptycaches!(plan)
    @test pipeline() == 2 * CACHE_BIG
    @test ticks(:loadsource) == 2
  end

  @testset "empty! and emptycaches!" begin
    reset_ticks!()
    plan, algo = planned()
    fill_caches() = inrun(algo, () -> begin
      @cached :shared empty_a(1)
      @cached :shared empty_b(1)
      @cached :algorithm empty_c(1)
    end)
    fill_caches()
    empty!(plan, :empty_a)
    @test nentries(plan, :empty_a) == 0
    @test nentries(plan, :empty_b) == 1
    fill_caches()
    @test (ticks(:emptya), ticks(:emptyb), ticks(:emptyc)) == (2, 1, 1)
    empty!(algo, :empty_c)
    @test nentries(algo, :empty_c) == 0
    @test nentries(plan, :empty_b) == 1
    fill_caches()
    @test (ticks(:emptya), ticks(:emptyb), ticks(:emptyc)) == (2, 1, 2)
    emptycaches!(plan)
    @test nentries(plan, :empty_a) == 0
    @test nentries(plan, :empty_b) == 0
    @test nentries(algo, :empty_c) == 1
    fill_caches()
    @test (ticks(:emptya), ticks(:emptyb), ticks(:emptyc)) == (3, 2, 2)
    emptycaches!(algo)
    @test nentries(algo, :empty_c) == 0
    fill_caches()
    @test (ticks(:emptya), ticks(:emptyb), ticks(:emptyc)) == (3, 2, 3)
  end

  @testset "cacheinfo" begin
    # A vector of named tuples sorted by name
    plan, algo = planned()
    inrun(algo, () -> begin
      @cached :shared name=:zeta info_work(1)
      @cached :shared name=:alpha info_work(1)
      @cached :shared name=:mid info_work(1)
    end)
    infos = cacheinfo(plan)
    @test infos isa AbstractVector
    @test [e.name for e in infos] == [:alpha, :mid, :zeta]
    @test all(e -> e isa NamedTuple{(:name, :scope, :hits, :misses, :entries, :maxsize, :bytes)}, infos)
    # One cache by its name
    @test cacheinfo(plan, :mid) == infos[2]
    @test isnothing(cacheinfo(plan, :nosuch))
    @test cacheinfo(build(plan)) isa AbstractVector
    reset_ticks!()
    plan, algo = planned()
    info(x) = inrun(algo, () -> @cached :shared maxsize=2 info_work(x))
    r = info(1)
    info(2)
    info(1)
    e = cacheentry(plan, :info_work)
    @test e.name === :info_work
    @test e.scope === :shared
    @test e.hits == 1
    @test e.misses == 2
    @test e.entries == 2
    @test e.maxsize == 2
    @test e.bytes >= 2 * sizeof(r)
    empty!(plan, :info_work)
    e = cacheentry(plan, :info_work)
    @test e === nothing || (e.entries == 0 && e.bytes < sizeof(r))

    inrun(algo, () -> @cached :algorithm name=:info_algo maxsize=3 info_work(3))
    e = cacheentry(algo, :info_algo)
    @test e.scope === :algorithm
    @test e.misses == 1
    @test e.hits == 0
    @test e.entries == 1
    @test e.maxsize == 3
  end

  @testset "Debug message" begin
    reset_ticks!()
    plan, algo = planned()
    @test_logs (:debug, r"debug_work") min_level = Base.CoreLogging.Debug match_mode = :any begin
      inrun(algo, () -> @cached :shared debug_work(1))
    end
    # The message names the cache and the scope
    logger = Test.TestLogger(min_level = Base.CoreLogging.Debug)
    Base.CoreLogging.with_logger(logger) do
      inrun(algo, () -> @cached :algorithm debug_work(2))
    end
    text(record) = string(record.message, " ", join((string(k, " ", v) for (k, v) in record.kwargs), " "))
    records = filter(r -> r.level == Base.CoreLogging.Debug && occursin("debug_work", text(r)), logger.logs)
    @test !isempty(records)
    @test any(r -> occursin("algorithm", text(r)), records)
  end

  @testset "Regressions" begin

    @testset "Arrays passed through get no origin when the key leaves them out" begin
      reset_ticks!()
      plan, algo = planned()
      A = [1, 2, 3, 10]
      n = 1
      @test inrun(algo, () -> @cached :shared key=(n,) key_pass(n, A)) === A
      @test computes(algo, A) == 1
      A[1] = 9
      @test computes(algo, A) == 1
      # Steps
      B = [1, 2, 3, 20]
      @test inrun(algo, () -> CachePassParams()(CacheProbeAlgo, B))[1] === B
      @test computes(algo, B) == 1
      B[1] = 9
      @test computes(algo, B) == 1
      @test ticks(:keyany) == 4
    end

    @testset "A result computed while its cache is emptied is stored" begin
      reset_ticks!()
      plan, algo = planned()
      CACHE_GATE[] = Base.Event()
      task = Threads.@spawn inrun(algo, () -> @cached :shared use_big(@cached :shared gated_big(2)))
      @test wait_until(() -> ticks(:gatedbig) == 1)
      empty!(plan, :gated_big)
      notify(CACHE_GATE[])
      status, result = run_with_timeout(() -> fetch(task))
      @test status === :ok
      status === :ok && @test result == 2 * CACHE_BIG
      @test nentries(plan, :gated_big) == 1
      @test inrun(algo, () -> @cached :shared use_big(@cached :shared gated_big(2))) == 2 * CACHE_BIG
      @test ticks(:gatedbig) == 1
    end

    @testset "Nested algorithms compute their state innermost first, each with its own stores" begin
      plan = toPlan(CachePrepOuterAlgo(inner = CachePrepInnerAlgo(n = 4)))
      reset_ticks!()
      empty!(CACHE_PREPARE_LOG)
      outer = build(plan)
      @test CACHE_PREPARE_LOG == [:inner, :outer]
      @test ticks(:prepinner) == 2
      @test reconstruct(outer, 1) == 6
      @test reconstruct(outer, 1) == 6
      @test ticks(:prepinner) == 2
      @test nentries(outer, :prep_inner_work) == 1
      @test nentries(outer.inner, :prep_inner_work) == 1
    end

    @testset "The first declaration sets maxsize" begin
      reset_ticks!()
      plan, algo = planned()
      for x in 1:3
        inrun(algo, () -> @cached :shared name=:declared maxsize=3 cache_call(x))
      end
      @test cacheentry(plan, :declared).maxsize == 3
      # Another declaration of the same cache does not change it
      @test inrun(algo, () -> @cached :shared name=:declared maxsize=1 cache_call(1)) == 1
      @test cacheentry(plan, :declared).maxsize == 3
      @test nentries(plan, :declared) == 3
      inrun(algo, () -> @cached :shared name=:declared maxsize=1 cache_call(4))
      @test nentries(plan, :declared) == 3
      @test ticks(:call) == 4
      # cachesize! does
      cachesize!(plan, :declared, 2)
      @test cacheentry(plan, :declared).maxsize == 2
      @test nentries(plan, :declared) <= 2
    end
  end

  @testset "A redefined step computes again" begin
    reset_ticks!()
    plan, algo = planned()
    p = CacheRevParams()
    @test inrun(algo, () -> p(CacheProbeAlgo, 1)) == 1
    @test inrun(algo, () -> p(CacheProbeAlgo, 1)) == 1
    @test ticks(:rev1) == 1
    Core.eval(Main, :(@cached :shared function (p::CacheRevParams)(::Type{<:AbstractCacheTestAlgo}, x)
      tick!(:rev2)
      return x + 10
    end))
    @test Base.invokelatest(inrun, algo, () -> p(CacheProbeAlgo, 1)) == 11
    @test ticks(:rev2) == 1
  end
end
