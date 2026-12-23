# State fields of algorithms: `@state` in `@reconstruction`, constructors, initstate, plans, runs, comparison, cache keys
# and docstrings

module StateTypes
using AbstractImageReconstruction
const AIR = AbstractImageReconstruction

abstract type AbstractStateAlgo <: AbstractImageReconstructionAlgorithm end

@parameter struct StateStep <: AbstractImageReconstructionParameters
  factor::Int = 2
end
(step::StateStep)(::Type{<:AbstractStateAlgo}, x) = step.factor * x

"""
    StateAlgo

Algorithm with state fields.
"""
@reconstruction mutable struct StateAlgo{S} <: AbstractStateAlgo
  step::S
  "Offset of the result."
  offset::Int = 0
  "Factor times offset, computed by initstate."
  @state scaled::Union{Nothing, Int} = nothing
  @state calls::Vector{Int} = Int[]
end
AIR.initstate(::Type{<:StateAlgo}, fields::NamedTuple) = (; scaled = fields.step.factor * fields.offset)
function AIR.perform(algo::StateAlgo, x::Int)
  push!(algo.calls, x)
  return algo.step(StateAlgo, x) + algo.scaled
end

# An immutable algorithm holds state in a mutable container
@reconstruction struct StateRefAlgo <: AbstractStateAlgo
  factor::Int = 1
  @state total::Base.RefValue{Int} = Ref(0)
end
AIR.initstate(::Type{<:StateRefAlgo}, fields::NamedTuple) = (; total = Ref(10 * fields.factor))
AIR.perform(algo::StateRefAlgo, x::Int) = (algo.total[] += x; algo.total[])
AIR.perform(algo::StateRefAlgo, f::Function) = f(algo)

struct StateMod <: AbstractModality end
const STATE_REGISTRY = AIR.PlanRegistry(paths = String[], modules = [StateTypes])
AIR.registry(::StateMod) = STATE_REGISTRY
AIR.modality(::Type{<:AbstractStateAlgo}) = StateMod()
end

using .StateTypes: StateStep, StateAlgo, StateRefAlgo, StateMod

const STATE_KEY_CALLS = Ref(0)
state_key_work(algo) = (STATE_KEY_CALLS[] += 1; algo.offset)

@testset "@state" begin
  @testset "Macro errors" begin
    # A state field without default is allowed, initstate gives its value
    @test expansion_error(:(@reconstruction mutable struct StateNoDefaultAlgo <: AbstractTestBase
      x::Int = 1
      @state nodefault::Int
    end)) === nothing
    err = expansion_error(:(@reconstruction struct StateNoFieldAlgo <: AbstractTestBase
      x::Int = 1
      @state 1 + 2
    end))
    @test err isa ArgumentError
    @test occursin("@state", sprint(showerror, err))
    for macroname in (Symbol("@parameter"), Symbol("@chain"))
      ex = Expr(:macrocall, macroname, LineNumberNode(1), :(struct StateInParams <: AbstractTestParameters
        x::Int = 1
        @state s::Int = 0
      end))
      err = expansion_error(ex)
      @test err isa ArgumentError
      @test occursin("@state", sprint(showerror, err))
    end
  end

  @testset "Constructors" begin
    # The struct holds the state fields
    @test (:scaled, :calls) ⊆ fieldnames(StateAlgo)
    algo = StateAlgo(step = StateStep(), offset = 1)
    @test algo.scaled == 2
    @test algo.calls == Int[]
    pos = StateAlgo(StateStep(), 1)
    @test pos.scaled == 2
    @test pos.offset == 1
    # A fresh default per construction
    @test algo.calls !== StateAlgo(step = StateStep()).calls
    @test pos.calls !== StateAlgo(StateStep(), 1).calls
    # State fields are no constructor arguments
    @test_throws MethodError StateAlgo(step = StateStep(), scaled = 1)
    @test_throws MethodError StateAlgo(StateStep(), 1, 2, Int[])
  end

  @testset "Plans do not see state" begin
    @test collect(propertynames(RecoPlan(StateAlgo))) == [:step, :offset]
    algo = StateAlgo(step = StateStep(factor = 3), offset = 2)
    algo.scaled = 99
    plan = toPlan(algo)
    @test collect(propertynames(plan)) == [:step, :offset]
    @test_throws Exception (plan.scaled = 1)
    @test getpath(plan, "offset") == 2
    @test_throws PlanError getpath(plan, "scaled")
    @test_logs (:warn, r"`scaled` is skipped") setAll!(plan; scaled = 1)
    @test plan.offset == 2
    io = IOBuffer()
    savePlan(io, plan, StateMod())
    text = String(take!(io))
    @test !occursin("scaled", text) && !occursin("calls", text)
    loaded = loadPlan(IOBuffer(text), StateMod())
    @test collect(propertynames(loaded)) == [:step, :offset]
    @test build(loaded).scaled == 6
  end

  @testset "build computes the state" begin
    algo = build(toPlan(StateAlgo(step = StateStep(factor = 3), offset = 2)))
    @test algo.scaled == 6
    @test build(RecoPlan(StateRefAlgo; factor = 2)).total[] == 20
    @test StateRefAlgo(factor = 2).total[] == 20
  end

  @testset "Steps write state during reconstruct" begin
    algo = build(RecoPlan(StateAlgo; step = StateStep(factor = 3), offset = 2))
    @test reconstruct(algo, 1) == 9
    @test reconstruct(algo, 2) == 12
    @test algo.calls == [1, 2]
    # One call per algorithm at a time
    ref = build(RecoPlan(StateRefAlgo))
    foreach(wait, [Threads.@spawn reconstruct(ref, 1) for _ in 1:100])
    @test ref.total[] == 110
  end

  @testset "==, hash, show and cache keys ignore state" begin
    a = StateRefAlgo(factor = 1)
    b = StateRefAlgo(factor = 1)
    b.total[] = 5
    @test a.total !== b.total
    @test a == b
    @test hash(a) == hash(b)
    @test sprint(show, a) == sprint(show, b)
    @test a != StateRefAlgo(factor = 2)

    algo = StateAlgo(step = StateStep(), offset = 1)
    shown = sprint(show, algo)
    algo.scaled = 42
    push!(algo.calls, 7)
    @test sprint(show, algo) == shown

    # The default key of an algorithm as an argument of a cached call
    runner = StateRefAlgo()
    STATE_KEY_CALLS[] = 0
    @test reconstruct(runner, _ -> @cached :algorithm state_key_work(algo)) == 1
    algo.scaled = 43
    push!(algo.calls, 8)
    @test reconstruct(runner, _ -> @cached :algorithm state_key_work(algo)) == 1
    @test STATE_KEY_CALLS[] == 1
  end

  @testset "Field docstrings" begin
    fields = Base.Docs.meta(StateTypes)[Base.Docs.Binding(StateTypes, :StateAlgo)].docs[Union{}].data[:fields]
    @test occursin("Factor times offset", string(fields[:scaled]))
    @test occursin("Offset of the result", string(fields[:offset]))
    @test fielddoc(RecoPlan(StateAlgo), "offset") == "Offset of the result."
  end
end
