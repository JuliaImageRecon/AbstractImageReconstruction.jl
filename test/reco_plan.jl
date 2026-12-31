@parameter struct PlanPreParams <: AbstractTestParameters
  frames::Vector{Int64} = Int64[]
  numAverages::Int64 = 1
end

@parameter struct PlanSolverParams <: AbstractTestParameters
  iterations::Int64 = 10
  reg::Float64 = 0.1
end

@parameter struct PlanFilterParams <: AbstractTestParameters
  test_angles::Vector{Float64}
  filter::Union{Nothing, Vector{Float64}} = nothing
end

@chain struct PlanOuterParams <: AbstractTestParameters
  pre::PlanPreParams
  reco::PlanFilterParams
end

@reconstruction struct PlanAlgo{P <: AbstractTestParameters, S <: AbstractTestParameters} <: AbstractTestBase
  pre::P
  solver::S
  scale::Float64 = 1.0
end
AIR.perform(algo::PlanAlgo, x) = algo.scale * x * algo.solver.iterations + length(algo.pre.frames)

@reconstruction mutable struct PlanTwoStepAlgo{A, B} <: AbstractTestBase
  first::A
  second::B
end
AIR.perform(algo::PlanTwoStepAlgo, x) = reconstruct(algo.second, reconstruct(algo.first, x))

@parameter struct PlanHolderParams <: AbstractTestParameters
  algo::AbstractTestBase
  label::String = "holder"
end

@testset "RecoPlan" begin
  pre = PlanPreParams(frames = collect(1:3))
  solver = PlanSolverParams(iterations = 2)
  algo = PlanAlgo(pre = pre, solver = solver, scale = 2.0)

  @testset "Algorithm plans have no parameter level" begin
    plan = RecoPlan(PlanAlgo)
    @test plan isa RecoPlan{PlanAlgo}
    @test Set(propertynames(plan)) == Set([:pre, :solver, :scale])
    @test !(:parameter in propertynames(plan))
    @test !(:_internals in propertynames(plan))
    @test all(name -> ismissing(getproperty(plan, name)), propertynames(plan))
  end

  @testset "Construction" begin
    # From algorithm
    plan_fromAlgo = toPlan(algo)
    @test plan_fromAlgo isa RecoPlan{PlanAlgo}
    @test plan_fromAlgo.pre isa RecoPlan{PlanPreParams}
    @test plan_fromAlgo.solver isa RecoPlan{PlanSolverParams}
    @test plan_fromAlgo.scale == 2.0
    @test AbstractTrees.parent(plan_fromAlgo.pre) === plan_fromAlgo

    # With kwarg constructor
    plan_fromKwargs = RecoPlan(PlanAlgo; pre = RecoPlan(PlanPreParams; frames = collect(1:3)),
      solver = RecoPlan(PlanSolverParams; iterations = 2), scale = 2.0)
    @test AbstractTrees.parent(plan_fromKwargs.pre) === plan_fromKwargs

    # Individually with setproperty!
    plan_pre = RecoPlan(PlanPreParams)
    plan_pre.frames = collect(1:3)
    @test build(plan_pre).frames == collect(1:3)
    @test build(plan_pre) isa PlanPreParams

    plan_set = RecoPlan(PlanAlgo)
    plan_set.pre = plan_pre
    plan_set.solver = solver
    plan_set.scale = 2
    @test plan_set.scale === 2.0
    @test AbstractTrees.parent(plan_pre) === plan_set

    for plan in (plan_fromAlgo, plan_fromKwargs, plan_set)
      built = build(plan)
      @test built isa PlanAlgo
      @test built.pre isa PlanPreParams
      @test built.pre.frames == collect(1:3)
      @test built.solver.iterations == 2
      @test built.scale == 2.0
      @test reconstruct(built, 1.0) == reconstruct(algo, 1.0)
      @test AIR.internals(built) !== AIR.internals(algo)
    end

    # Parameters set as values become plans
    @test plan_set.solver isa RecoPlan{PlanSolverParams}
    @test build(plan_set).solver == solver
    # Defaults of the algorithm are used for missing fields
    @test build(RecoPlan(PlanAlgo; pre = pre, solver = solver)).scale == 1.0
  end

  @testset "Type checking of algorithm fields" begin
    plan = RecoPlan(PlanAlgo)
    @test_throws Exception plan.scale = "Test"
    @test ismissing(plan.scale)
    @test_throws Exception plan.pre = 42
    @test_throws Exception plan.pre = RecoPlan(PlanTwoStepAlgo)
    plan.pre = RecoPlan(PlanFilterParams)
    @test plan.pre isa RecoPlan{PlanFilterParams}
    plan.pre = missing
    @test ismissing(plan.pre)
    @test_throws Exception plan.doesntExist = 42
  end

  @testset "Nested algorithms" begin
    first_algo = PlanAlgo(pre = pre, solver = solver)
    second_algo = PlanAlgo(pre = PlanPreParams(), solver = PlanSolverParams(iterations = 3), scale = 0.5)
    two_step = PlanTwoStepAlgo(first = first_algo, second = second_algo)

    plan = toPlan(two_step)
    @test plan isa RecoPlan{PlanTwoStepAlgo}
    @test Set(propertynames(plan)) == Set([:first, :second])
    @test plan.first isa RecoPlan{PlanAlgo}
    @test plan.second isa RecoPlan{PlanAlgo}
    @test plan.first.pre isa RecoPlan{PlanPreParams}
    @test plan.second.solver.iterations == 3

    # Traversal
    @test AbstractTrees.parent(plan.first) === plan
    @test AbstractTrees.parent(plan.first.pre) === plan.first
    @test length(children(plan)) == 2
    @test plan.first in children(plan)
    @test plan.second in children(plan)
    @test parentproperty(plan.second) == :second
    @test parentproperties(plan.first.pre) == [:first, :pre]

    built = build(plan)
    @test built isa PlanTwoStepAlgo
    @test built.first isa PlanAlgo
    @test built.second.scale == 0.5
    @test AIR.internals(built.first) !== AIR.internals(first_algo)
    @test reconstruct(built, 1.0) == reconstruct(two_step, 1.0)
  end

  @testset "Algorithm as a field of a parameter" begin
    holder = PlanHolderParams(algo = algo)
    plan = toPlan(holder)
    @test plan.algo isa RecoPlan{PlanAlgo}
    @test plan.algo.pre isa RecoPlan{PlanPreParams}
    @test AbstractTrees.parent(plan.algo) === plan
    built = build(plan)
    @test built.algo isa PlanAlgo
    @test built.label == "holder"
    @test reconstruct(built.algo, 1.0) == reconstruct(algo, 1.0)
  end

  @testset "Copy" begin
    two_step = PlanTwoStepAlgo(first = algo, second = PlanAlgo(pre = PlanPreParams(), solver = solver))
    plan = toPlan(two_step)
    plan_copy = copy(plan)
    @test plan_copy isa RecoPlan{PlanTwoStepAlgo}
    @test plan_copy !== plan
    @test plan_copy.first !== plan.first
    @test plan_copy.first.pre !== plan.first.pre
    @test AbstractTrees.parent(plan_copy.first) === plan_copy
    @test AbstractTrees.parent(plan_copy.first.pre) === plan_copy.first
    @test plan_copy.first.scale == plan.first.scale

    plan_copy.first.pre.frames = [42]
    plan_copy.first.scale = 7.0
    @test plan.first.pre.frames == collect(1:3)
    @test plan.first.scale == 2.0
    @test build(plan_copy).first.scale == 7.0
  end

  @testset "SetAll!" begin
    two_step = PlanTwoStepAlgo(first = algo, second = PlanAlgo(pre = PlanPreParams(), solver = solver))
    plan = toPlan(two_step)

    # Reaches parameters inside nested algorithms
    setAll!(plan, :iterations, 7)
    @test plan.first.solver.iterations == 7
    @test plan.second.solver.iterations == 7

    # Reaches fields of the algorithms themselves
    setAll!(plan; scale = 3.0, numAverages = 2)
    @test plan.first.scale == 3.0
    @test plan.second.scale == 3.0
    @test plan.first.pre.numAverages == 2

    # Dicts
    setAll!(plan, Dict{Symbol, Any}(:reg => 0.5))
    @test plan.first.solver.reg == 0.5
    setAll!(plan, Dict{String, Any}("reg" => 0.25, "scale" => 4.0))
    @test plan.second.solver.reg == 0.25
    @test plan.second.scale == 4.0

    built = build(plan)
    @test built.first.solver.iterations == 7
    @test built.second.scale == 4.0
  end

  @testset "Clear" begin
    plan = toPlan(PlanTwoStepAlgo(first = algo, second = algo))
    clear!(plan)
    @test plan.first isa RecoPlan{PlanAlgo}
    @test ismissing(plan.first.scale)
    @test plan.first.pre isa RecoPlan{PlanPreParams}
    @test ismissing(plan.first.pre.frames)
    clear!(plan, false)
    @test ismissing(plan.first)
    @test ismissing(plan.second)
  end

  @testset "Show" begin
    plan = toPlan(PlanTwoStepAlgo(first = algo, second = algo))
    short = sprint(show, plan)
    @test occursin("PlanTwoStepAlgo", short)
    tree = sprint(show, MIME"text/plain"(), plan)
    @test occursin("PlanTwoStepAlgo", tree)
    @test occursin("first", tree)
    @test occursin("second", tree)
    @test !occursin("parameter", tree)
    tree = sprint(show, MIME"text/plain"(), toPlan(algo))
    @test occursin("pre", tree)
    @test occursin("scale", tree)
  end

  @testset "Properties" begin
    # Test parameter with union property type
    plan = RecoPlan(PlanFilterParams)
    instance = nothing
    test_angles = collect(range(0, π, 16))

    @testset "Setter/Getter" begin
      # Init missing
      @test ismissing(plan.test_angles)
      @test ismissing(plan.filter)

      # Set/get
      plan.test_angles = test_angles
      @test plan.test_angles == test_angles
      @test_throws Exception plan.doesntExist = 42

      # Type checking
      plan.filter = nothing
      @test isnothing(plan.filter)
      @test_throws Exception plan.filter = "Test"
      @test isnothing(plan.filter)
      plan.filter = missing
      @test ismissing(plan.filter)
      plan.filter = [0.2]
      @test plan.filter == [0.2]

      # Clearing
      clear!(plan)
      @test ismissing(plan.test_angles)
      @test ismissing(plan.filter)

      # Used during construction
      plan.test_angles = test_angles
      instance = build(plan)
      @test instance.test_angles == test_angles
      @test isnothing(instance.filter) # Default kwarg
    end

    outer = RecoPlan(PlanOuterParams)
    incorrect = RecoPlan(PlanPreParams)
    @testset "Nested Plans" begin
      # Type checking
      @test_throws Exception outer.reco = incorrect
      outer.reco = instance
      @test outer.reco isa RecoPlan{PlanFilterParams}
      @test outer.reco.test_angles == instance.test_angles
      outer.reco = plan
      @test outer.reco == plan
      # Clearing
      plan.test_angles = test_angles
      @test !ismissing(outer.reco.test_angles)
      clear!(outer)
      @test ismissing(outer.reco.test_angles)
      clear!(outer, false)
      @test ismissing(outer.reco)
    end

    @testset "SetAll!" begin
      # setAll! variants
      clear!(plan)
      # Kwargs
      setAll!(plan; test_angles = test_angles, filter = nothing)
      @test plan.test_angles == test_angles
      @test isnothing(plan.filter)
      clear!(plan)
      # Dict{Symbol}
      setAll!(plan, Dict{Symbol, Any}(:test_angles => test_angles, :filter => nothing))
      @test plan.test_angles == test_angles
      @test isnothing(plan.filter)
      clear!(plan)
      # Dict{String}
      setAll!(plan, Dict{String, Any}("test_angles" => test_angles, "filter" => nothing))
      @test plan.test_angles == test_angles
      @test isnothing(plan.filter)
      clear!(plan)
      # Nested plan
      outer.reco = plan
      setAll!(plan; test_angles = test_angles, filter = nothing)
      @test plan.test_angles == test_angles
      @test isnothing(plan.filter)
      clear!(plan)
    end

    @testset "Property names" begin
      # Property names and filtering
      struct PlanUnderscoreParameters <: AbstractImageReconstructionParameters
        a::Int64
        b::Float64
        _c::String
      end
      test = RecoPlan(PlanUnderscoreParameters)
      @test in(:a, collect(propertynames(test)))
      @test in(:b, collect(propertynames(test)))
      @test !in(:c, collect(propertynames(test)))
      @test !in(:_c, collect(propertynames(test)))
    end
  end

  @testset "Observables" begin
    plan = RecoPlan(PlanFilterParams)
    test_angles = collect(range(0, π, 16))
    observed = Ref{Bool}()
    fun = (val) -> observed[] = true
    on(fun, plan, :test_angles)
    plan.test_angles = test_angles
    @test observed[]
    observed[] = false
    try
      plan.test_angles = "Test"
    catch e
    end
    @test !(observed[])

    off(plan, :test_angles, fun)
    plan.test_angles = test_angles
    @test !(observed[])

    obsv = plan[:test_angles]
    @test obsv isa Observable

    # clear! keeps the listeners
    on(fun, plan, :test_angles)
    clear!(plan)
    plan.test_angles = test_angles
    @test observed[]

    # Fields of algorithm plans are observable
    algo_plan = RecoPlan(PlanAlgo)
    observed[] = false
    on(fun, algo_plan, :scale)
    algo_plan.scale = 2.0
    @test observed[]
    @test algo_plan[:scale] isa Observable
  end
end
