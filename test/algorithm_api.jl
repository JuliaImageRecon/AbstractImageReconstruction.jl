@testset "Example" begin
  # The radon example is mostly covered by the Literate.jl examples; this checks that it runs.
  pre = RadonPreprocessingParameters(frames = collect(1:3))
  algo = DirectRadonAlgorithm(pre = pre, reco = RadonBackprojectionParameters(; angles, shape))

  @test isready(algo)
  reco_1 = reconstruct(algo, sinograms)
  @test isready(algo)
  @test size(reco_1, 4) == 3

  reco_2 = reconstruct(build(toPlan(algo)), sinograms)
  @test isapprox(reco_1, reco_2)
end

@testset "@reconstruction" begin

  @testset "Immutable algorithm without type parameters" begin
    @reconstruction struct ApiFixedAlgo <: AbstractTestBase
      factor::Float64 = 2.0
      offset::Int
    end
    AIR.perform(algo::ApiFixedAlgo, x) = algo.factor * x + algo.offset

    @test !ismutabletype(ApiFixedAlgo)
    @test supertype(ApiFixedAlgo) === AbstractTestBase

    # Keyword constructor with defaults
    algo = ApiFixedAlgo(offset = 1)
    @test algo.factor == 2.0
    @test algo.offset == 1
    @test ApiFixedAlgo(factor = 3.0, offset = 2).factor == 3.0
    # Fields without default are required keywords
    @test_throws UndefKeywordError ApiFixedAlgo()
    @test_throws UndefKeywordError ApiFixedAlgo(factor = 1.0)

    # Positional constructor over the visible fields
    algo_pos = ApiFixedAlgo(3.0, 4)
    @test algo_pos.factor == 3.0
    @test algo_pos.offset == 4

    # One hidden field holding the internals
    @test fieldnames(ApiFixedAlgo) == (:factor, :offset, :_internals)
    @test fieldtype(ApiFixedAlgo, :_internals) === AIR.AlgorithmInternals
    @test AIR.internals(algo) isa AIR.AlgorithmInternals
    # Both constructors create fresh internals
    @test AIR.internals(algo) !== AIR.internals(ApiFixedAlgo(offset = 1))
    @test AIR.internals(algo_pos) !== AIR.internals(ApiFixedAlgo(3.0, 4))

    # Immutable
    @test_throws Exception (algo.factor = 5.0)

    @test reconstruct(algo, 3) == 7.0
  end

  @testset "Mutable algorithm" begin
    @reconstruction mutable struct ApiMutableAlgo <: AbstractTestBase
      factor::Float64 = 1.0
      name::String = "mutable"
    end
    AIR.perform(algo::ApiMutableAlgo, x) = algo.factor * x

    @test ismutabletype(ApiMutableAlgo)
    algo = ApiMutableAlgo()
    @test algo.name == "mutable"
    @test reconstruct(algo, 2.0) == 2.0
    algo.factor = 3.0
    @test algo.factor == 3.0
    @test reconstruct(algo, 2.0) == 6.0
    @test ApiMutableAlgo(5.0, "positional").name == "positional"
  end

  @testset "Type parameters" begin
    @reconstruction struct ApiGenericAlgo{A, B <: Real} <: AbstractTestBase
      a::A
      b::B = 1
    end
    AIR.perform(algo::ApiGenericAlgo, x) = (algo.a, algo.b * x)

    algo = ApiGenericAlgo(a = "x")
    @test algo isa ApiGenericAlgo{String, Int}
    @test algo.b == 1
    algo_pos = ApiGenericAlgo(:y, 2.0)
    @test algo_pos isa ApiGenericAlgo{Symbol, Float64}
    @test reconstruct(algo_pos, 3) == (:y, 6.0)
    @test AIR.internals(algo) isa AIR.AlgorithmInternals
    @test_throws Exception ApiGenericAlgo(a = 1, b = "not real")
  end

  @testset "Mutable algorithm with type parameters" begin
    @reconstruction mutable struct ApiMutableGenericAlgo{S} <: AbstractTestBase
      step::S
      scale::Float64 = 1.0
    end
    algo = ApiMutableGenericAlgo(step = 1)
    @test algo isa ApiMutableGenericAlgo{Int}
    algo.step = 2
    algo.scale = 0.5
    @test algo.step == 2
    @test algo.scale == 0.5
  end

  @testset "Parametric supertype" begin
    abstract type ApiParametricBase{P} <: AbstractTestBase end
    @reconstruction struct ApiParametricAlgo{P} <: ApiParametricBase{P}
      step::P
    end
    algo = ApiParametricAlgo(step = 1.0)
    @test algo isa ApiParametricBase{Float64}
  end

  @testset "No supertype" begin
    @reconstruction struct ApiNoBaseAlgo
      value::Int = 1
    end
    @test ApiNoBaseAlgo() isa AbstractImageReconstructionAlgorithm
    @test supertype(ApiNoBaseAlgo) === AbstractImageReconstructionAlgorithm
  end

  @testset "No fields" begin
    @reconstruction struct ApiEmptyAlgo <: AbstractTestBase end
    AIR.perform(::ApiEmptyAlgo) = :empty
    algo = ApiEmptyAlgo()
    @test algo isa ApiEmptyAlgo
    @test AIR.internals(algo) isa AIR.AlgorithmInternals
    @test reconstruct(algo) == :empty
  end

  @testset "Docstrings" begin
    """
        ApiDocumentedAlgo

    Docstring of the documented algorithm.
    """
    @reconstruction struct ApiDocumentedAlgo <: AbstractTestBase
      "Docstring of a field."
      factor::Float64 = 1.0
      "Docstring of another field."
      offset::Int
    end

    @test fieldnames(ApiDocumentedAlgo) == (:factor, :offset, :_internals)
    @test ApiDocumentedAlgo(offset = 2).factor == 1.0
    @test occursin("Docstring of the documented algorithm", string(@doc ApiDocumentedAlgo))
  end

  @testset "Field kinds" begin
    @reconstruction mutable struct ApiFieldKindsAlgo <: AbstractTestBase
      const id::Int = 1
      @atomic count::Int = 0
      untyped = nothing
      buffer::Vector{Int} = Int[]
    end

    algo = ApiFieldKindsAlgo()
    @test algo.id == 1
    @test algo.count == 0
    @test algo.untyped === nothing
    @test algo.buffer == Int[]
    @test_throws ErrorException setproperty!(algo, :id, 2)
    @atomic algo.count = 5
    @test (@atomic algo.count) == 5
    algo.untyped = "anything"
    @test algo.untyped == "anything"
    # Defaults are evaluated per construction
    @test ApiFieldKindsAlgo().buffer !== ApiFieldKindsAlgo().buffer
  end

  @testset "constructor = false with @reconstruction_internals" begin
    @reconstruction constructor = false struct ApiCustomAlgo <: AbstractTestBase
      factor::Float64
      offset::Float64
    end

    # No generated constructors
    @test_throws MethodError ApiCustomAlgo(factor = 1.0, offset = 0.0)
    @test_throws MethodError ApiCustomAlgo(1.0, 0.0)

    ApiCustomAlgo(; factor = 2.0, offset = factor / 2) =
      ApiCustomAlgo(factor, offset, @reconstruction_internals ApiCustomAlgo)
    AIR.perform(algo::ApiCustomAlgo, x) = algo.factor * x + algo.offset

    algo = ApiCustomAlgo()
    @test algo.factor == 2.0
    @test algo.offset == 1.0
    @test AIR.internals(algo) isa AIR.AlgorithmInternals
    @test AIR.internals(algo) !== AIR.internals(ApiCustomAlgo())
    @test reconstruct(algo, 1.0) == 3.0

    # The custom keyword constructor is used by build
    built = build(RecoPlan(ApiCustomAlgo; factor = 4.0))
    @test built isa ApiCustomAlgo
    @test built.factor == 4.0
    @test built.offset == 2.0
  end

  @testset "constructor = false with type parameters and AlgorithmInternals()" begin
    @reconstruction constructor = false struct ApiCustomGenericAlgo{T} <: AbstractTestBase
      data::Vector{T}
    end
    ApiCustomGenericAlgo(; data = [1.0]) =
      ApiCustomGenericAlgo{eltype(data)}(data, AIR.AlgorithmInternals())
    ApiCustomGenericAlgo(data::Vector{T}, scale::T) where T =
      ApiCustomGenericAlgo{T}(data .* scale, @reconstruction_internals ApiCustomGenericAlgo)
    AIR.perform(algo::ApiCustomGenericAlgo) = sum(algo.data)

    algo = ApiCustomGenericAlgo(data = [1, 2, 3])
    @test algo isa ApiCustomGenericAlgo{Int}
    @test reconstruct(algo) == 6
    algo2 = ApiCustomGenericAlgo([1.0, 2.0], 2.0)
    @test algo2.data == [2.0, 4.0]
    @test reconstruct(algo2) == 6.0
    @test AIR.internals(algo) !== AIR.internals(algo2)
  end

  @testset "Algorithm without the macro" begin
    struct ApiManualAlgo <: AbstractTestBase
      factor::Float64
      _internals::AIR.AlgorithmInternals
    end
    ApiManualAlgo(; factor = 1.0) = ApiManualAlgo(factor, AIR.AlgorithmInternals())
    AIR.internals(algo::ApiManualAlgo) = algo._internals
    AIR.perform(algo::ApiManualAlgo, x) = algo.factor * x

    algo = ApiManualAlgo(factor = 2.0)
    @test isready(algo)
    @test reconstruct(algo, 3.0) == 6.0
    @test isready(algo)
    @test lock(() -> :locked, algo) == :locked
    wait(algo)

    results = fetch.([Threads.@spawn reconstruct(algo, Float64(i)) for i in 1:10])
    @test results == 2.0 .* (1:10)

    # Fields starting with `_` are not properties of plans
    plan = toPlan(algo)
    @test plan isa RecoPlan{ApiManualAlgo}
    @test collect(propertynames(plan)) == [:factor]
    copy_algo = build(plan)
    @test copy_algo isa ApiManualAlgo
    @test copy_algo.factor == 2.0
    @test AIR.internals(copy_algo) !== AIR.internals(algo)
  end

  @testset "Hidden field name is reserved" begin
    err = definition_error(:(@reconstruction struct ApiReservedFieldAlgo <: AbstractTestBase
      _internals::Int = 1
    end))
    @test err isa ArgumentError
    @test occursin("_internals", sprint(showerror, err))
  end

  @testset "Missing internals" begin
    struct ApiNoInternalsAlgo <: AbstractTestBase
      factor::Float64
    end
    AIR.perform(algo::ApiNoInternalsAlgo, x) = algo.factor * x
    algo = ApiNoInternalsAlgo(2.0)
    status, err = run_with_timeout(() -> reconstruct(algo, 1.0); timeout = 10.0)
    @test status === :error
    @test err isa ArgumentError
    @test occursin("ApiNoInternalsAlgo", sprint(showerror, err))
    status, err = run_with_timeout(() -> lock(() -> 1, algo); timeout = 10.0)
    @test status === :error
    @test err isa ArgumentError
    # perform itself needs no internals
    @test AIR.perform(algo, 1.0) == 2.0
  end

  @testset "Options" begin
    # The hash option is removed
    err = expansion_error(:(@reconstruction hash = true struct ApiHashAlgo <: AbstractTestBase
      x::Int = 1
    end))
    @test err isa Exception
    @test !isdefined(Main, :ApiHashAlgo)
    @test expansion_error(:(@reconstruction foo struct ApiOptionAlgo x::Int = 1 end)) isa Exception
    @test expansion_error(:(@reconstruction 42)) isa Exception
  end

  @testset "Supertype check (issue #45)" begin
    err = expansion_error(:(@reconstruction struct ApiWrongBaseAlgo <: AbstractTestParameters
      x::Int = 1
    end))
    @test err isa Exception
    @test occursin("AbstractTestParameters", sprint(showerror, err))
    @test !isdefined(Main, :ApiWrongBaseAlgo)

    err = expansion_error(:(@reconstruction struct ApiWrongBaseAlgo2 <: Number
      x::Int = 1
    end))
    @test err isa Exception
    @test occursin("Number", sprint(showerror, err))

    # Valid supertypes expand
    @test expansion_error(:(@reconstruction struct ApiRightBaseAlgo <: AbstractTestBase
      x::Int = 1
    end)) === nothing
    @test expansion_error(:(@reconstruction struct ApiRightBaseAlgo2 <: AbstractImageReconstructionAlgorithm
      x::Int = 1
    end)) === nothing
  end
end

@testset "algorithmtype" begin
  @reconstruction struct ApiTypedAlgo{A, B} <: AbstractTestBase
    a::A
    b::B
  end
  algo = ApiTypedAlgo(a = 1, b = 2.0)
  @test AIR.algorithmtype(algo) === ApiTypedAlgo
  @test AIR.algorithmtype(algo) !== typeof(algo)

  @reconstruction struct ApiUntypedAlgo <: AbstractTestBase
    a::Int = 1
  end
  @test AIR.algorithmtype(ApiUntypedAlgo()) === ApiUntypedAlgo
end

@testset "Steps receive the algorithm type" begin
  @parameter struct ApiRecordStep <: AbstractTestParameters
    log::Vector{Any} = Any[]
    offset::Int = 1
  end
  function (step::ApiRecordStep)(::Type{T}, x) where {T <: AbstractImageReconstructionAlgorithm}
    push!(step.log, T)
    return x + step.offset
  end

  @chain struct ApiRecordChain <: AbstractTestParameters
    first::ApiRecordStep
    second::ApiRecordStep
  end

  @reconstruction struct ApiStepAlgo{S} <: AbstractTestBase
    step::S
  end
  AIR.perform(algo::ApiStepAlgo, x) = algo.step(algo, x)

  @reconstruction struct ApiExplicitStepAlgo{S} <: AbstractTestBase
    step::S
  end
  AIR.perform(algo::ApiExplicitStepAlgo, x) = algo.step(AIR.algorithmtype(algo), x)

  @testset "Instance call forwards to the algorithm type" begin
    step = ApiRecordStep()
    algo = ApiStepAlgo(step = step)
    @test reconstruct(algo, 1) == 2
    @test step.log == [ApiStepAlgo]
    # Calling the step directly with the instance
    @test step(algo, 2) == 3
    @test step.log == [ApiStepAlgo, ApiStepAlgo]
  end

  @testset "Explicit algorithm type" begin
    step = ApiRecordStep()
    @test reconstruct(ApiExplicitStepAlgo(step = step), 1) == 2
    @test step.log == [ApiExplicitStepAlgo]
  end

  @testset "Chains" begin
    step1 = ApiRecordStep(offset = 1)
    step2 = ApiRecordStep(offset = 10)
    chain = ApiRecordChain(first = step1, second = step2)
    @test reconstruct(ApiStepAlgo(step = chain), 0) == 11
    @test step1.log == [ApiStepAlgo]
    @test step2.log == [ApiStepAlgo]
    @test reconstruct(ApiExplicitStepAlgo(step = chain), 0) == 11
    @test step1.log == [ApiStepAlgo, ApiExplicitStepAlgo]
    @test step2.log == [ApiStepAlgo, ApiExplicitStepAlgo]
  end
end

@testset "perform and reconstruct" begin
  @reconstruction struct ApiInputsAlgo <: AbstractTestBase
    offset::Int = 0
  end
  AIR.perform(algo::ApiInputsAlgo) = algo.offset
  AIR.perform(algo::ApiInputsAlgo, x::Number) = algo.offset + x
  AIR.perform(algo::ApiInputsAlgo, x, y, z) = algo.offset + x + y + z

  algo = ApiInputsAlgo(offset = 10)

  @testset "Zero, one and several inputs" begin
    @test reconstruct(algo) == 10
    @test reconstruct(algo, 1) == 11
    @test reconstruct(algo, 1, 2, 3) == 16
    @test isready(algo)
  end

  @testset "Calling perform directly" begin
    @test AIR.perform(algo, 1) == 11
    @test AIR.perform(algo) == 10
  end

  @testset "Missing perform" begin
    for inputs in (("text",), (1, 2), (1, "a", :b, 4))
      err = try
        reconstruct(algo, inputs...)
        nothing
      catch e
        e
      end
      @test err isa ArgumentError
      msg = sprint(showerror, err)
      @test occursin("ApiInputsAlgo", msg)
      @test occursin("perform", msg)
      @test isready(algo)
    end
    err = try
      reconstruct(algo, "text")
    catch e
      e
    end
    @test occursin("String", sprint(showerror, err))

    @reconstruction struct ApiNoPerformAlgo <: AbstractTestBase end
    no_perform = ApiNoPerformAlgo()
    @test_throws ArgumentError reconstruct(no_perform)
    @test_throws ArgumentError AIR.perform(no_perform, 1.0)
    err = try
      AIR.perform(no_perform, 1.0)
    catch e
      e
    end
    @test occursin("ApiNoPerformAlgo", sprint(showerror, err))
    @test occursin("perform", sprint(showerror, err))
    # A failed call passes the turn on
    @test isready(no_perform)
  end

  @testset "Errors are rethrown" begin
    struct ApiTestError <: Exception
      value::Any
    end
    @reconstruction struct ApiThrowingAlgo <: AbstractTestBase end
    AIR.perform(::ApiThrowingAlgo, x) = throw(ApiTestError(x))

    throwing = ApiThrowingAlgo()
    @test_throws ApiTestError reconstruct(throwing, 1)
    err = try
      reconstruct(throwing, 2)
    catch e
      e
    end
    @test err == ApiTestError(2)
    @test isready(throwing)
  end
end

@testset "prepare" begin
  @reconstruction struct ApiPreparedAlgo <: AbstractTestBase
    calls::Base.RefValue{Int} = Ref(0)
    ready_during_prepare::Base.RefValue{Any} = Ref{Any}(missing)
    factor::Int = 2
  end
  function AIR.prepare(algo::ApiPreparedAlgo)
    algo.calls[] += 1
    algo.ready_during_prepare[] = isready(algo)
    return :ignored
  end
  AIR.perform(algo::ApiPreparedAlgo, x) = algo.factor * x

  @reconstruction struct ApiUnpreparedAlgo <: AbstractTestBase
    factor::Int = 2
  end

  @testset "Default" begin
    @test AIR.prepare(ApiUnpreparedAlgo()) === nothing
    @test build(RecoPlan(ApiUnpreparedAlgo)) isa ApiUnpreparedAlgo
  end

  @testset "Called by build" begin
    calls = Ref(0)
    plan = RecoPlan(ApiPreparedAlgo; calls = calls)
    algo = build(plan)
    # build returns the algorithm, not the result of prepare
    @test algo isa ApiPreparedAlgo
    @test calls[] == 1
    # prepare runs in a turn of the algorithm
    @test algo.ready_during_prepare[] === false
    @test isready(algo)
    @test reconstruct(algo, 2) == 4
    @test calls[] == 1

    build(plan)
    @test calls[] == 2
  end

  @testset "Calling the algorithm itself inside prepare throws" begin
    @reconstruction struct ApiSelfPreparingAlgo <: AbstractTestBase
      mode::Symbol = :reconstruct
    end
    AIR.perform(::ApiSelfPreparingAlgo, x) = x
    function AIR.prepare(algo::ApiSelfPreparingAlgo)
      algo.mode === :reconstruct ? reconstruct(algo, 1) : lock(() -> 1, algo)
      return nothing
    end
    for mode in (:reconstruct, :lock)
      status, err = run_with_timeout(() -> build(RecoPlan(ApiSelfPreparingAlgo; mode = mode)); timeout = 10.0)
      @test status === :error
      @test err isa ArgumentError
    end
  end

  @testset "Nested algorithms are prepared" begin
    @reconstruction struct ApiPreparedOuter{I} <: AbstractTestBase
      inner::I
      calls::Base.RefValue{Int} = Ref(0)
    end
    AIR.prepare(algo::ApiPreparedOuter) = (algo.calls[] += 1; nothing)

    inner_calls = Ref(0)
    outer_calls = Ref(0)
    # Set the fields one by one: setAll! in the keyword constructor of RecoPlan would also set `inner.calls`
    plan = RecoPlan(ApiPreparedOuter)
    plan.inner = RecoPlan(ApiPreparedAlgo; calls = inner_calls)
    plan.calls = outer_calls
    algo = build(plan)
    @test algo.inner isa ApiPreparedAlgo
    @test inner_calls[] == 1
    @test outer_calls[] == 1
  end
end

@testset "@parameter" begin
  @testset "Basic parameter definition with explicit base" begin
    @parameter struct SimpleParams <: AbstractTestParameters
      value::Float64
      iterations::Int64 = 10
    end

    @test @isdefined SimpleParams

    p = SimpleParams(value = 1.5)
    @test p.value == 1.5
    @test p.iterations == 10
    @test p isa AbstractTestParameters
  end

  @testset "Documented parameter" begin
    """
        This is a test string
    """
    @parameter struct DocParams
      value::Int64 = 42
    end

    @test @isdefined DocParams
    p = DocParams(;value = 42)
    @test p.value == 42
  end

  @testset "Empty parameter" begin
    @parameter struct EmptyParams
      # NOP
    end

    @test @isdefined EmptyParams
    p = EmptyParams()
    @test p isa EmptyParams
  end

  @testset "Parameter definition without explicit base" begin
    @parameter struct NoBaseParams
      x::Int
    end

    @test @isdefined NoBaseParams

    p2 = NoBaseParams(x = 3)
    @test p2.x == 3
    @test p2 isa AbstractImageReconstructionParameters
  end

  @testset "Parametric parameter type" begin
    @parameter struct ParametricParams{T} <: AbstractTestParameters
      x::T
      y::Int = 1
    end

    @test @isdefined ParametricParams

    p3 = ParametricParams(x = 2.5)
    @test p3.x == 2.5
    @test p3.y == 1
    @test p3 isa ParametricParams{Float64}
  end

  @testset "Parametric base type" begin
    abstract type AbstractParametricBaseParams{T} <: AbstractTestParameters end
    @parameter struct ParametricBaseParams{T} <: AbstractParametricBaseParams{T}
      value::T
    end

    @test @isdefined ParametricBaseParams

    param = ParametricBaseParams(value = 42)
    @test param.value == 42
  end

  @testset "@validate" begin
    @parameter struct ValidatedParams <: AbstractTestParameters
      a::Int
      b::Int
      @validate begin
        @assert a < b "a must be less than b"
      end
    end

    good = ValidatedParams(a = 1, b = 2)
    @test_nowarn validate!(good)
    @test good.a == 1
    @test good.b == 2

    @test_throws AssertionError ValidatedParams(a = 3, b = 2)
  end

  @testset "@validate with parametric type" begin
    @parameter struct ValidatedWithTParams{T} <: AbstractTestParameters
      a::T
      b::T
      @validate begin
        @assert a < b "a must be less than b"
      end
    end

    good = ValidatedWithTParams(a = 1, b = 2)
    @test_nowarn validate!(good)
    @test good.a == 1
    @test good.b == 2

    @test_throws AssertionError ValidatedWithTParams(a = 3, b = 2)
  end

  @testset "constructor=false disables keyword constructor" begin
    @parameter constructor=false struct NoConstructorParams <: AbstractTestParameters
      value::Float64
      multiplier::Int
    end

    @test @isdefined NoConstructorParams

    # Keyword constructor should NOT be generated
    @test_throws MethodError NoConstructorParams(value = 1.0)

    # But positional constructor should still work (Julia default)
    p = NoConstructorParams(1.0, 2)
    @test p.value == 1.0
    @test p.multiplier == 2
  end

  @testset "constructor=false with @validate requires manual validate! call" begin
    @parameter constructor=false struct ManualValidateParams <: AbstractTestParameters
      field::Int
      @validate begin
        @assert field > 0 "field must be positive"
      end
    end

    # Custom constructor that manually calls validate!
    function ManualValidateParams(field::Int, validate::Bool)
      params = ManualValidateParams(field)
      if validate
        validate!(params)
      end
      return params
    end

    # Valid case - validation passes
    p = ManualValidateParams(5, true)
    @test p.field == 5

    # Invalid case - validation throws
    @test_throws AssertionError ManualValidateParams(-1, true)

    # Bypass validation in custom constructor
    p_bypassed = ManualValidateParams(-1, false)
    @test p_bypassed.field == -1
  end

  @testset "Algorithm as a field" begin
    @reconstruction struct ApiFieldAlgo <: AbstractTestBase
      factor::Int = 2
    end
    @parameter struct ApiAlgoHolderParams <: AbstractTestParameters
      algo::AbstractTestBase
    end
    holder = ApiAlgoHolderParams(algo = ApiFieldAlgo())
    @test holder.algo isa ApiFieldAlgo
  end

  @testset "Supertype check (issue #45)" begin
    err = expansion_error(:(@parameter struct ApiWrongBaseParams <: AbstractTestBase
      x::Int = 1
    end))
    @test err isa Exception
    @test occursin("AbstractTestBase", sprint(showerror, err))
    @test !isdefined(Main, :ApiWrongBaseParams)

    err = expansion_error(:(@parameter mutable struct ApiWrongBaseParams2 <: Number
      x::Int = 1
    end))
    @test err isa Exception
    @test occursin("Number", sprint(showerror, err))

    @test expansion_error(:(@parameter struct ApiRightBaseParams <: AbstractTestParameters
      x::Int = 1
    end)) === nothing
  end

  @testset "Options" begin
    @test expansion_error(:(@parameter hash = true struct ApiHashParams
      x::Int = 1
    end)) isa Exception
    @test expansion_error(:(@parameter hash = false struct ApiHashParams2
      x::Int = 1
    end)) isa Exception
  end
end

@testset "@chain" begin
  # Helper parameter types for chaining
  @parameter struct AddParams <: AbstractTestParameters
    offset::Float64
  end

  function (p::AddParams)(::Type{<:AbstractImageReconstructionAlgorithm}, x::Float64)
    return x + p.offset
  end

  @parameter struct MulParams <: AbstractTestParameters
    factor::Float64
  end

  function (p::MulParams)(::Type{<:AbstractImageReconstructionAlgorithm}, x::Float64)
    return x * p.factor
  end

  # Dummy algorithm type for type-based calls
  struct DummyAlgo <: AbstractTestBase end

  @testset "Basic chain definition" begin
    @chain struct AddThenMul <: AbstractTestParameters
      add::AddParams
      mul::MulParams
    end

    @test @isdefined AddThenMul

    # Check struct properties
    @test hasfield(AddThenMul, :add)
    @test hasfield(AddThenMul, :mul)
    @test AddThenMul(;
      add = AddParams(offset = 1.0),
      mul = MulParams(factor = 2.0),
    ) isa AddThenMul

    chain = AddThenMul(
      add = AddParams(offset = 2.0),
      mul = MulParams(factor = 3.0),
    )

    # Type-based call
    result_type_based = chain(DummyAlgo, 4.0)
    @test result_type_based == (4.0 + 2.0) * 3.0

    # Instance-based call forwards to the algorithm type
    algo_instance = DummyAlgo()
    result_instance = chain(algo_instance, 4.0)
    @test result_instance == result_type_based
  end

  @testset "Documented chain" begin
    """
        This is a test string
    """
    @chain struct DocChain <: AbstractTestParameters
      add::AddParams
      mul::MulParams
    end

    @test @isdefined DocChain
  end

  @testset "Parametric chain with custom base" begin
    @chain struct GenericChain{P} <: AbstractTestParameters
      step::P
    end

    @test @isdefined GenericChain

    step_param = AddParams(offset = 5.0)
    chain = GenericChain(step = step_param)

    # Type-based call
    @test chain(DummyAlgo, 1.0) == 6.0

    # Ensure subtype relationship holds
    @test chain isa AbstractTestParameters
    @test chain isa AbstractImageReconstructionParameters
  end

  @testset "Chain with multiple steps" begin
    @parameter struct PowParams <: AbstractTestParameters
      power::Int
    end

    function (p::PowParams)(::Type{<:AbstractImageReconstructionAlgorithm}, x::Float64)
      return x^p.power
    end

    @chain struct ComplexChain <: AbstractTestParameters
      add::AddParams
      mul::MulParams
      pow::PowParams
    end

    chain = ComplexChain(
      add = AddParams(offset = 1.0),
      mul = MulParams(factor = 2.0),
      pow = PowParams(power = 2),
    )

    # ((x + 1) * 2)^2
    @test chain(DummyAlgo, 3.0) == ((3.0 + 1.0) * 2.0)^2
  end

  @testset "constructor=false disables keyword constructor" begin
    @chain constructor=false struct NoConstructorChain <: AbstractTestParameters
      add::AddParams
      mul::MulParams
    end

    @test @isdefined NoConstructorChain
    @test hasfield(NoConstructorChain, :add)
    @test hasfield(NoConstructorChain, :mul)

    # Keyword constructor should NOT be generated
    @test_throws MethodError NoConstructorChain(; add = AddParams(1.0), mul = MulParams(2.0))

    # But positional constructor should still work
    chain = NoConstructorChain(AddParams(1.0), MulParams(2.0))
    @test chain(DummyAlgo, 4.0) == (4.0 + 1.0) * 2.0
  end

  @testset "constructor=false with @validate requires manual validate! call" begin
    @parameter struct ValidatedStepParams <: AbstractTestParameters
      value::Int
      @validate begin
        @assert value >= 0 "value must be non-negative"
      end
    end

    function (p::ValidatedStepParams)(::Type{<:AbstractImageReconstructionAlgorithm}, x::Float64)
      return x + Float64(p.value)
    end

    @chain constructor=false struct ManualValidateChain <: AbstractTestParameters
      step::ValidatedStepParams
      @validate begin
        @assert step.value < 100 "step value must be less than 100"
      end
    end

    # Custom constructor that manually calls validate!
    function ManualValidateChain(step::ValidatedStepParams, validate::Bool)
      chain = ManualValidateChain(step)
      if validate
        validate!(step)
        validate!(chain)
      end
      return chain
    end

    # Valid case
    c = ManualValidateChain(ValidatedStepParams(5), true)
    @test c(DummyAlgo, 10.0) == 15.0

    # Invalid chain validation - step.value >= 100 fails chain validation
    @test_throws AssertionError ManualValidateChain(ValidatedStepParams(150), true)

    # Invalid step validation - negative value fails step validation
    @test_throws AssertionError ManualValidateChain(ValidatedStepParams(-1), true)
  end

  @testset "Supertype check (issue #45)" begin
    err = expansion_error(:(@chain struct ApiWrongBaseChain <: AbstractTestBase
      add::AddParams
    end))
    @test err isa Exception
    @test occursin("AbstractTestBase", sprint(showerror, err))
    @test !isdefined(Main, :ApiWrongBaseChain)

    @test expansion_error(:(@chain struct ApiRightBaseChain <: AbstractTestParameters
      add::AddParams
    end)) === nothing
  end

  @testset "Options" begin
    @test expansion_error(:(@chain hash = true struct ApiHashChain
      add::AddParams
    end)) isa Exception
  end
end

@testset "Comparing and printing algorithms" begin
  # Immutable algorithms compare by their visible fields, not by their internals
  @test ApiFixedAlgo(offset = 1) == ApiFixedAlgo(offset = 1)
  @test isequal(ApiFixedAlgo(offset = 1), ApiFixedAlgo(offset = 1))
  @test hash(ApiFixedAlgo(offset = 1)) == hash(ApiFixedAlgo(offset = 1))
  @test ApiFixedAlgo(offset = 1) != ApiFixedAlgo(offset = 2)
  step = ApiRecordStep()
  @test ApiStepAlgo(step = step) == ApiStepAlgo(step = step)
  @test hash(ApiStepAlgo(step = step)) == hash(ApiStepAlgo(step = step))
  # Fields compare like fields of parameters: a different parameter with a vector field is not equal
  @test ApiStepAlgo(step = step) != ApiStepAlgo(step = ApiRecordStep())
  @test length(Set([ApiFixedAlgo(offset = 1), ApiFixedAlgo(offset = 1), ApiFixedAlgo(offset = 3)])) == 2

  # Mutable algorithms compare by identity, like mutable parameters
  m = ApiMutableAlgo()
  @test m == m
  @test m != ApiMutableAlgo()
  @test hash(m) == hash(m)

  # Printing shows the visible fields
  printed = sprint(show, ApiFixedAlgo(factor = 3.0, offset = 7))
  @test occursin("ApiFixedAlgo", printed)
  @test occursin("3.0", printed)
  @test occursin("7", printed)
  @test !occursin("_internals", printed)
  @test !occursin("AlgorithmInternals", printed)
  @test !occursin("AlgorithmInternals", sprint(show, MIME"text/plain"(), ApiFixedAlgo(offset = 7)))
end

@testset "Removed interface" begin
  for name in (:ProcessResultCache, :AbstractUtilityReconstructionParameters, :process, :parameter, :loadListener,
               :plan_sweep, :ThreadPools, :Scratch, :LRUCache)
    @test !isdefined(AbstractImageReconstruction, name)
  end

  exported = names(AbstractImageReconstruction)
  # Every export is defined
  @test all(name -> isdefined(AbstractImageReconstruction, name), exported)
  for name in (:put!, :take!, :process, :parameter, :ProcessResultCache, :AbstractUtilityReconstructionParameters)
    @test !(name in exported)
  end
  for name in (:reconstruct, Symbol("@reconstruction"), Symbol("@reconstruction_internals"),
               Symbol("@parameter"), Symbol("@chain"))
    @test name in exported
  end
  if VERSION >= v"1.11"
    for name in (:perform, :prepare, :algorithmtype, :internals, :AlgorithmInternals)
      @test Base.ispublic(AbstractImageReconstruction, name)
    end
  end

  @reconstruction struct ApiRemovedAlgo <: AbstractTestBase
    x::Int = 1
  end
  @parameter struct ApiRemovedParams <: AbstractTestParameters
    x::Int = 1
  end
  # No result channel interface and no lock without a function
  @test !hasmethod(put!, Tuple{ApiRemovedAlgo, Any})
  @test !hasmethod(take!, Tuple{ApiRemovedAlgo})
  @test !hasmethod(lock, Tuple{ApiRemovedAlgo})
  @test !hasmethod(unlock, Tuple{ApiRemovedAlgo})
  # No two-argument validate!
  @test !hasmethod(validate!, Tuple{ApiRemovedAlgo, ApiRemovedParams})
  @test !hasmethod(validate!, Tuple{Type{ApiRemovedAlgo}, ApiRemovedParams})
  # No generated hash methods
  @test which(hash, Tuple{ApiRemovedParams, UInt}).module === Base

  # Unused dependencies
  project = TOML.parsefile(joinpath(pkgdir(AbstractImageReconstruction), "Project.toml"))
  for dep in ("ThreadPools", "Scratch", "LRUCache")
    @test !haskey(project["deps"], dep)
  end
end
