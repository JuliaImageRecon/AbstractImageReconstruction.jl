# Construction of algorithms without plans: cache stores and scopes, `withcaches`, `initstate` and state, nested
# algorithms and custom constructors. Plans are a layer on top and appear only in their own testset. Uses the counters
# and `cacheinfo` helpers of caching.jl.

con_model(n) = (tick!(:conmodel); collect(1.0:n))
con_own(n) = (tick!(:conown); n)
con_run(x) = (tick!(:conrun); x)
con_work(x) = (tick!(:conwork); x)

# Algorithm whose state comes from `initstate`, with a cached call in each scope
@reconstruction struct ConAlgo <: AbstractTestBase
  n::Int = 3
  offset::Int = 0
  @state model::Vector{Float64}
  @state own::Int
end
const CON_FIELDS = Any[]
function AIR.initstate(::Type{<:ConAlgo}, fields::NamedTuple)
  push!(CON_FIELDS, fields)
  model = @cached :shared maxsize=4 con_model(fields.n)
  own = @cached :algorithm con_own(fields.n)
  return (; model, own)
end
AIR.perform(algo::ConAlgo, x) = sum(algo.model) + algo.offset + (@cached :algorithm con_run(x))

# Algorithm without state that runs the function it is given
@reconstruction struct ConProbe <: AbstractTestBase
  label::Int = 0
end
AIR.perform(algo::ConProbe, f::Function) = f(algo)

# State that sets a type parameter
@reconstruction struct ConParamAlgo{S <: Real, M} <: AbstractTestBase
  scale::S = 1.0
  @state model::M
end
AIR.initstate(::Type{<:ConParamAlgo}, fields::NamedTuple) = (; model = fill(fields.scale, 2))
AIR.perform(algo::ConParamAlgo, x) = sum(algo.model) * x

# State fields with and without defaults
@reconstruction struct ConDefaultAlgo <: AbstractTestBase
  give::Bool = true
  @state required::Int
  @state optional::Vector{Int} = Int[]
end
AIR.initstate(::Type{<:ConDefaultAlgo}, fields::NamedTuple) = fields.give ? (; required = 1) : (;)

# An outer algorithm with state from its inner algorithm
@reconstruction struct ConOuter{I} <: AbstractTestBase
  inner::I
  @state total::Float64
  @state own::Int
end
function AIR.initstate(::Type{<:ConOuter}, fields::NamedTuple)
  total = sum(@cached :shared maxsize=4 con_model(fields.inner.n))
  own = @cached :algorithm con_own(fields.inner.n)
  return (; total, own)
end
AIR.perform(algo::ConOuter, x) = reconstruct(algo.inner, x) + algo.total

# A custom constructor that computes the state itself
@parameter struct ConConverted{G} <: AbstractTestParameters
  grid::G
  weight::Float64 = 0.5
  limit::Union{Nothing, Float64} = nothing
  count::Int = 1
end
@reconstruction constructor = false struct ConCustom{T} <: AbstractTestBase
  factor::T
  @state doubled::T
end
ConCustom(; factor = 1.0) = ConCustom(factor, 2 * factor, @reconstruction_internals ConCustom)
AIR.perform(algo::ConCustom, f::Function) = f(algo)

# A custom constructor that computes the state with cached calls
@reconstruction constructor = false struct ConCustomCached <: AbstractTestBase
  n::Int
  @state model::Vector{Float64}
  @state own::Int
end
function ConCustomCached(; n = 3)
  internals = @reconstruction_internals ConCustomCached
  model, own = AIR.withinternals(ConCustomCached, internals) do
    (@cached(:shared, maxsize=4, con_model(n)), @cached(:algorithm, con_own(n)))
  end
  return ConCustomCached(n, model, own, internals)
end

# initstate that returns a name that is no state field
@reconstruction struct ConWrongStateAlgo <: AbstractTestBase
  x::Int = 1
  @state s::Int = 0
end
AIR.initstate(::Type{<:ConWrongStateAlgo}, fields::NamedTuple) = (; s = 1, x = 2)

# Validation runs before the state is computed
const CON_VALIDATED_STATE = Ref(0)
@reconstruction struct ConValidated <: AbstractTestBase
  n::Int = 1
  @state m::Int
  @validate begin
    n > 0 || throw(ArgumentError("n must be positive"))
  end
end
AIR.initstate(::Type{<:ConValidated}, fields::NamedTuple) = (CON_VALIDATED_STATE[] += 1; (; m = fields.n))

@testset "Construction" begin

  @testset "Direct construction works and is isolated" begin
    reset_ticks!()
    algo = ConAlgo(n = 3, offset = 1)
    @test algo.model == [1.0, 2.0, 3.0]
    @test algo.own == 3
    @test ticks(:conmodel) == 1
    @test reconstruct(algo, 2) == 6 + 1 + 2
    @test reconstruct(algo, 2) == 9
    @test ticks(:conrun) == 1
    @test nentries(algo, :con_run) == 1
    # Another algorithm shares nothing, not even :shared caches
    other = ConAlgo(n = 3, offset = 1)
    @test ticks(:conmodel) == 2
    @test reconstruct(other, 2) == 9
    @test ticks(:conrun) == 2
    @test ConAlgo(3, 1).model == algo.model
    @test ticks(:conmodel) == 3
    # :shared caches of an isolated algorithm are kept by the algorithm across runs
    p1, p2 = ConProbe(), ConProbe()
    @test inrun(p1, () -> @cached :shared con_work(1)) == 1
    @test inrun(p1, () -> @cached :shared con_work(1)) == 1
    @test ticks(:conwork) == 1
    inrun(p2, () -> @cached :shared con_work(1))
    @test ticks(:conwork) == 2
  end

  @testset "withcaches shares :shared between the algorithms constructed in it" begin
    reset_ticks!()
    store = AIR.CacheStore()
    a, b, p1, p2 = AIR.withcaches(store) do
      (ConAlgo(n = 3), ConAlgo(n = 3, offset = 2), ConProbe(), ConProbe())
    end
    @test ticks(:conmodel) == 1
    @test a.model === b.model
    # :algorithm caches are not shared
    @test ticks(:conown) == 2
    @test nentries(store, :con_model) == 1
    @test cacheentry(store, :con_model).hits == 1
    @test cacheentry(store, :con_model).scope === :shared
    # Runs after the context use the store too
    inrun(p1, () -> @cached :shared con_work(1))
    inrun(p2, () -> @cached :shared con_work(1))
    @test ticks(:conwork) == 1
    @test nentries(store, :con_work) == 1
    # An algorithm constructed outside does not
    inrun(ConProbe(), () -> @cached :shared con_work(1))
    @test ticks(:conwork) == 2
    # A second context with the same store
    AIR.withcaches(() -> ConAlgo(n = 3), store)
    @test ticks(:conmodel) == 1
  end

  @testset "cachesize!, cacheinfo and emptycaches! on a CacheStore" begin
    reset_ticks!()
    store = AIR.CacheStore()
    AIR.withcaches(store) do
      foreach(n -> ConAlgo(n = n), 1:3)
    end
    @test ticks(:conmodel) == 3
    info = cacheinfo(store)
    @test issorted(info; by = c -> string(c.name))
    entry = cacheentry(store, :con_model)
    @test entry.entries == 3
    @test entry.misses == 3
    @test entry.bytes > 0
    # The :algorithm caches are not in the store
    @test cacheentry(store, :con_own) === nothing
    @test cachesize!(store, :con_model, 2) == 2
    @test nentries(store, :con_model) == 2
    @test cacheentry(store, :con_model).maxsize == 2
    @test_throws ArgumentError cachesize!(store, :con_model, -1)
    emptycaches!(store)
    @test nentries(store, :con_model) == 0
    AIR.withcaches(() -> ConAlgo(n = 3), store)
    @test ticks(:conmodel) == 4
    # On an algorithm: its :algorithm store
    algo = AIR.withcaches(() -> ConAlgo(n = 3), store)
    @test nentries(algo, :con_own) == 1
    emptycaches!(algo)
    @test nentries(algo, :con_own) == 0
    @test cachesize!(algo, :con_run, 0) == 0
    reconstruct(algo, 1)
    reconstruct(algo, 1)
    @test ticks(:conrun) == 2
  end

  @testset "initstate gets the fields and runs with both stores in scope" begin
    reset_ticks!()
    empty!(CON_FIELDS)
    store = AIR.CacheStore()
    a = AIR.withcaches(() -> ConAlgo(n = 2, offset = 5), store)
    @test only(CON_FIELDS) === (n = 2, offset = 5)
    b = AIR.withcaches(() -> ConAlgo(2, 7), store)
    @test CON_FIELDS[2] === (n = 2, offset = 7)
    # The :shared call hits on the second construction, the :algorithm call goes to the store of each algorithm
    @test ticks(:conmodel) == 1
    @test cacheentry(store, :con_model).hits == 1
    @test ticks(:conown) == 2
    @test nentries(a, :con_own) == 1
    @test nentries(b, :con_own) == 1
    # Without state, the default initstate
    @test AIR.initstate(ConProbe, (label = 0,)) == (;)
  end

  @testset "State from initstate sets a type parameter" begin
    algo = ConParamAlgo(scale = 2.0)
    @test algo isa ConParamAlgo{Float64, Vector{Float64}}
    @test isconcretetype(fieldtype(typeof(algo), :model))
    @test ConParamAlgo(scale = 2) isa ConParamAlgo{Int, Vector{Int}}
    @test ConParamAlgo(3) isa ConParamAlgo{Int, Vector{Int}}
    # Constructors infer the type
    @test (@inferred ConParamAlgo(2.0)) isa ConParamAlgo{Float64, Vector{Float64}}
    @test (@inferred ConParamAlgo(scale = 2.0)) isa ConParamAlgo{Float64, Vector{Float64}}
    @test reconstruct(algo, 2) == 8.0
    @test (@inferred AIR.perform(algo, 2)) == 8.0
  end

  @testset "State without default missing from initstate" begin
    algo = ConDefaultAlgo()
    @test algo.required == 1
    @test algo.optional == Int[]
    @test algo.optional !== ConDefaultAlgo().optional
    err = thrown(() -> ConDefaultAlgo(give = false))
    @test err isa ArgumentError
    @test occursin("required", errmessage(err))
    @test !occursin("optional", errmessage(err))
    @test thrown(() -> ConDefaultAlgo(false)) isa ArgumentError
    # A name that is no state field
    err = thrown(() -> ConWrongStateAlgo())
    @test err isa ArgumentError
    @test occursin("`x`", errmessage(err))
  end

  @testset "Nested algorithms have their own :algorithm stores and share :shared" begin
    reset_ticks!()
    store = AIR.CacheStore()
    outer = AIR.withcaches(() -> ConOuter(inner = ConAlgo(n = 3)), store)
    @test outer.total == 6.0
    @test ticks(:conmodel) == 1
    @test ticks(:conown) == 2
    @test nentries(outer, :con_own) == 1
    @test nentries(outer.inner, :con_own) == 1
    # A nested run uses the stores of the inner algorithm
    @test reconstruct(outer, 1) == 6.0 + 1 + 6.0
    @test reconstruct(outer, 1) == 13.0
    @test ticks(:conrun) == 1
    @test nentries(outer.inner, :con_run) == 1
    @test nentries(outer, :con_run) == 0
    @test reconstruct(outer.inner, 1) == 7.0
    @test ticks(:conrun) == 1
    # Constructed without a context, each algorithm is isolated
    ConOuter(inner = ConAlgo(n = 3))
    @test ticks(:conmodel) == 3
  end

  @testset "constructor = false" begin
    reset_ticks!()
    store = AIR.CacheStore()
    algo = AIR.withcaches(() -> ConCustom(factor = 2.0), store)
    @test algo.doubled == 4.0
    @test algo isa ConCustom{Float64}
    # The internals take the :shared store of the context
    inrun(algo, () -> @cached :shared con_work(1))
    inrun(AIR.withcaches(() -> ConCustom(), store), () -> @cached :shared con_work(1))
    @test ticks(:conwork) == 1
    @test nentries(store, :con_work) == 1
    inrun(algo, () -> @cached :algorithm name=:con_custom_own con_work(2))
    @test nentries(algo, :con_custom_own) == 1
    # Without a context, isolated
    inrun(ConCustom(), () -> @cached :shared con_work(1))
    @test ticks(:conwork) == 3
    # Cached calls in the constructor with the stores of the new algorithm
    a = AIR.withcaches(() -> ConCustomCached(n = 2), store)
    b = AIR.withcaches(() -> ConCustomCached(n = 2), store)
    @test a.model == [1.0, 2.0]
    @test a.model === b.model
    @test ticks(:conmodel) == 1
    @test ticks(:conown) == 2
    @test nentries(store, :con_model) == 1
    @test nentries(a, :con_own) == 1
  end

  @testset "Caching does not depend on plans" begin
    for file in readdir(joinpath(pkgdir(AIR), "src", "Caching"); join = true)
      @test !occursin("RecoPlan", read(file, String))
    end
  end

  @testset "build uses the store of the plan" begin
    reset_ticks!()
    plan = RecoPlan(ConAlgo; n = 3)
    a = build(plan)
    b = build(plan)
    @test a.model === b.model
    @test ticks(:conmodel) == 1
    @test cacheentry(plan, :con_model).hits == 1
    # A rebuild after a change of a parameter the cached call does not use
    plan.offset = 2
    @test build(plan).offset == 2
    @test ticks(:conmodel) == 1
    plan.n = 4
    build(plan)
    @test ticks(:conmodel) == 2
    plan.n = 3
    build(plan)
    @test ticks(:conmodel) == 2
    @test cacheentry(plan, :con_model).hits == 3
    # A context around build does not replace the store of the plan
    other = AIR.CacheStore()
    AIR.withcaches(() -> build(plan), other)
    @test nentries(other, :con_model) == 0
    # The sizes of the plan apply to its store
    cachesize!(plan, :con_model, 1)
    @test nentries(plan, :con_model) == 1
    emptycaches!(plan)
    @test nentries(plan, :con_model) == 0
    # Nested plans: one store for the tree, own :algorithm stores
    reset_ticks!()
    outerplan = RecoPlan(ConOuter; inner = RecoPlan(ConAlgo; n = 5))
    outer = build(outerplan)
    @test ticks(:conmodel) == 1
    @test nentries(outerplan, :con_model) == 1
    @test nentries(outer, :con_own) == 1
    @test nentries(outer.inner, :con_own) == 1
    build(outerplan)
    @test ticks(:conmodel) == 1
  end

  @testset "Keywords are converted, also for types with type parameters" begin
    params = ConConverted(grid = 1:2, weight = 1, limit = 2f0)
    @test params.weight === 1.0 && params.limit === 2.0
    @test params.grid === 1:2
    @test isnothing(ConConverted(grid = 1, limit = nothing).limit)
    @test_throws InexactError ConConverted(grid = 1, count = 1.5)
  end

  @testset "Validation runs before initstate" begin
    CON_VALIDATED_STATE[] = 0
    @test_throws ArgumentError ConValidated(n = -1)
    @test_throws PlanErrors build(RecoPlan(ConValidated; n = -1))
    @test CON_VALIDATED_STATE[] == 0
    @test ConValidated(n = 2).m == 2
    @test CON_VALIDATED_STATE[] == 1
  end
end
