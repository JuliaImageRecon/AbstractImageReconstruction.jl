@testset "Plan keywords" begin
  # The values of a plan by path, to compare a plan before and after a failed call
  function snapshot(plan)
    values = Dict{String, Any}()
    function walk(p, prefix)
      for name in propertynames(p)
        value = getproperty(p, name)
        path = isempty(prefix) ? string(name) : string(prefix, ".", name)
        if value isa RecoPlan
          values[path] = typeof(value)
          walk(value, path)
        else
          values[path] = value
        end
      end
    end
    walk(plan, "")
    return values
  end

  @testset "Flat" begin
    plan = pt_twostep()
    setAll!(plan; iterations = 20)
    @test plan.first.solver.iterations == 20
    @test plan.second.solver.iterations == 20
    # A name on several levels
    setAll!(plan; scale = 3.0, numAverages = 2)
    @test plan.scale == 3.0
    @test plan.first.scale == 3.0
    @test plan.second.scale == 3.0
    @test plan.first.pre.numAverages == 2
    @test plan.second.pre.numAverages == 2
    # Conversion
    setAll!(plan; reg = 1)
    @test plan.first.solver.reg === 1.0
    algo = build(plan)
    @test algo.second.solver.iterations == 20
    @test algo.scale == 3.0
  end

  @testset "Nested" begin
    plan = pt_twostep()
    setAll!(plan; second = (; iterations = 3), iterations = 20)
    @test plan.first.solver.iterations == 20
    @test plan.second.solver.iterations == 3

    # Order of the keywords does not matter
    plan = pt_twostep()
    setAll!(plan; iterations = 20, second = (; iterations = 3))
    @test plan.first.solver.iterations == 20
    @test plan.second.solver.iterations == 3

    # Nested keywords are flat in their subtree
    plan = pt_twostep()
    setAll!(plan; first = (; scale = 0.25))
    @test plan.first.scale == 0.25
    @test plan.scale == 1.0
    @test plan.second.scale == 0.5

    # The more specific keyword wins
    plan = pt_twostep()
    setAll!(plan; first = (; numAverages = 4, pre = (; numAverages = 5)), numAverages = 2)
    @test plan.first.pre.numAverages == 5
    @test plan.second.pre.numAverages == 2
    plan = pt_twostep()
    setAll!(plan; first = (; pre = (; numAverages = 5), numAverages = 4), numAverages = 2)
    @test plan.first.pre.numAverages == 5
    @test plan.second.pre.numAverages == 2

    # A nested subtree of a parameter
    chain = RecoPlan(PtChain; pre = RecoPlan(PtPre), solver = RecoPlan(PtSolver))
    setAll!(chain; solver = (; reg = 0.5))
    @test chain.solver.reg == 0.5
    @test build(chain).solver.reg == 0.5
  end

  @testset "Plans and parameters replace subtrees first" begin
    for kwargs in ((; iterations = 20, first = pt_plan(iterations = 1)),
                   (; first = pt_plan(iterations = 1), iterations = 20))
      plan = pt_twostep()
      setAll!(plan; kwargs...)
      @test plan.first.solver.iterations == 20
      @test plan.second.solver.iterations == 20
      @test AbstractTrees.parent(plan.first) === plan
    end

    # Then nested values apply to the new subtree
    plan = pt_twostep()
    setAll!(plan; second = (; pre = (; numAverages = 3)), first = pt_plan(), numAverages = 7)
    @test plan.first.pre.numAverages == 7
    @test plan.second.pre.numAverages == 3

    # A parameter value replaces a subtree too; it becomes a plan that flat keywords reach into
    for kwargs in ((; first = PtSolver(iterations = 4), iterations = 20),
                   (; iterations = 20, first = PtSolver(iterations = 4)))
      plan = pt_twostep()
      setAll!(plan; kwargs...)
      @test plan.first isa RecoPlan{PtSolver}
      @test AbstractTrees.parent(plan.first) === plan
      @test plan.first.iterations == 20
      @test plan.second.solver.iterations == 20
    end
    plan = pt_twostep()
    setAll!(plan; second = (; solver = PtSolver(iterations = 4)), reg = 0.5)
    @test plan.second.solver isa RecoPlan{PtSolver}
    @test plan.second.solver.iterations == 4
    @test plan.second.solver.reg == 0.5
  end

  @testset "NamedTuples" begin
    # For a property that holds no plan it is a value
    plan = RecoPlan(PtOptions)
    setAll!(plan; opts = (; a = 1, b = 2), iterations = 3)
    @test plan.opts == (; a = 1, b = 2)
    @test plan.iterations == 3
    @test build(plan).opts == (; a = 1, b = 2)

    # For a missing property whose type accepts a NamedTuple it is a value
    plan = RecoPlan(PtTwoStep)
    setAll!(plan; first = (; a = 1))
    @test plan.first == (; a = 1)

    # For a missing property whose type does not accept a NamedTuple, an error
    plan = RecoPlan(PtAlgo)
    err = caught(() -> setAll!(plan; pre = (; frames = [1])))
    @test err isa PlanErrors
    @test occursin("pre", errtext(err))
    @test ismissing(plan.pre)
  end

  @testset "Unknown names" begin
    # Skipped with a warning that suggests similar names; the other keywords are set
    plan = pt_twostep()
    @test_logs (:warn, r"`iteration` is skipped.*`iterations`") setAll!(plan; iteration = 3, scale = 2.0)
    @test plan.scale == 2.0
    @test plan.first.solver.iterations != 3

    plan = pt_twostep()
    before = snapshot(plan)
    @test_logs (:warn, r"`numAverage` is skipped.*`numAverages`") setAll!(plan; second = (; numAverage = 3))
    @test isequal(snapshot(plan), before)

    # A name that exists only outside the subtree of a nested keyword
    @test_logs (:warn, r"`iterations` is skipped") setAll!(plan; first = (; pre = (; iterations = 3)))
    @test isequal(snapshot(plan), before)

    # A name of a step that another keyword replaces, in either order
    for kws in ((; pre = PtLabelInt(), numAverages = 2), (; numAverages = 2, pre = PtLabelInt()))
      algo = RecoPlan(PtAlgo; pre = RecoPlan(PtPre), solver = RecoPlan(PtSolver))
      @test_logs (:warn, r"`numAverages` is skipped") setAll!(algo; kws...)
      @test algo.pre isa RecoPlan{PtLabelInt}
    end
  end

  @testset "Values that fit no property" begin
    plan = pt_twostep()
    before = snapshot(plan)
    err = caught(() -> setAll!(plan; iterations = "many"))
    @test err isa PlanErrors
    @test occursin("iterations", errtext(err))
    @test isequal(snapshot(plan), before)

    err = caught(() -> setAll!(plan; second = (; scale = "x")))
    @test err isa PlanErrors
    @test occursin("scale", errtext(err))
    @test isequal(snapshot(plan), before)

    # A value that fits some of the properties of its name sets those
    pair = RecoPlan(PtPair; first = RecoPlan(PtLabelString), second = RecoPlan(PtLabelInt))
    setAll!(pair; label = "b")
    @test pair.first.label == "b"
    @test ismissing(pair.second.label)
    setAll!(pair; label = 5)
    @test pair.first.label == "b"
    @test pair.second.label == 5
  end

  @testset "Nothing changes on error" begin
    plan = pt_twostep()
    calls = Ref(0)
    on(_ -> calls[] += 1, plan, :scale)
    before = snapshot(plan)
    old_first = plan.first
    for kwargs in ((; scale = 9.0, iterations = "x"),
                   (; iterations = "x", scale = 9.0),
                   (; first = pt_plan(iterations = 1), second = (; reg = "x")),
                   (; numAverages = 3, second = (; pre = (; numAverages = "x"))))
      @test caught(() -> setAll!(plan; kwargs...)) isa PlanErrors
      @test isequal(snapshot(plan), before)
      @test plan.first === old_first
    end
    @test calls[] == 0
  end

  @testset "Dicts" begin
    plan = pt_twostep()
    setAll!(plan, Dict("iterations" => 20))
    @test plan.first.solver.iterations == 20
    setAll!(plan, Dict(:iterations => 21))
    @test plan.second.solver.iterations == 21
    setAll!(plan, Dict{String, Any}("reg" => 0.25, "scale" => 4.0))
    @test plan.second.solver.reg == 0.25
    @test plan.scale == 4.0
    setAll!(plan, Dict{Symbol, Any}(:reg => 0.5))
    @test plan.first.solver.reg == 0.5
    setAll!(plan, Dict("second" => (; iterations = 3), "iterations" => 30))
    @test plan.first.solver.iterations == 30
    @test plan.second.solver.iterations == 3
    before = snapshot(plan)
    @test_logs (:warn, r"`iteration` is skipped") setAll!(plan, Dict("iteration" => 1))
    @test caught(() -> setAll!(plan, Dict(:scale => 1.0, :iterations => "x"))) isa PlanErrors
    @test isequal(snapshot(plan), before)
  end

  @testset "Keywords and links" begin
    plan = pt_plan()
    plan.scale = missing
    link!(pt_countf, plan, :scale, plan.pre, :frames)
    setAll!(plan; frames = [1, 2, 3, 4])
    @test plan.scale == 4.0
    @test isderived(plan, :scale)
    setAll!(plan; scale = 0.5)
    @test !isderived(plan, :scale)
    @test plan.scale == 0.5
  end

  @testset "RecoPlan(T; kwargs...)" begin
    # Only the plan's own properties are set
    plan = RecoPlan(PtTwoStep; first = pt_plan(), second = pt_plan(scale = 0.5), scale = 3.0)
    @test plan.scale == 3.0
    @test plan.first.scale == 2.0
    @test plan.second.scale == 0.5
    @test AbstractTrees.parent(plan.first) === plan

    inner = RecoPlan(PtPre; numAverages = 2)
    plan = RecoPlan(PtAlgo; pre = inner, solver = RecoPlan(PtSolver), scale = 4.0)
    @test plan.pre === inner
    @test plan.pre.numAverages == 2
    @test build(plan).scale == 4.0

    # Parameters given as values become plans
    plan = RecoPlan(PtAlgo; pre = PtPre(frames = [1, 2]), solver = PtSolver(), scale = 4.0)
    @test plan.pre isa RecoPlan{PtPre}
    @test AbstractTrees.parent(plan.pre) === plan
    @test plan.pre.frames == [1, 2]

    # A nested NamedTuple for a subplan that is not given
    @test caught(() -> RecoPlan(PtAlgo; pre = (; frames = [1]))) isa PlanErrors

    # A name that is not a property of the plan
    err = caught(() -> RecoPlan(PtAlgo; iterations = 3))
    @test err isa PlanErrors
    @test occursin("iterations", errtext(err))
    @test caught(() -> RecoPlan(PtAlgo; scale = "x")) isa PlanErrors
  end
end

@testset "Plans given as values" begin
  @testset "A plan with a parent only at its place" begin
    # Same name, same tree, but outside the scope of the keyword
    plan = pt_twostep()
    v = plan.first.pre
    err = caught(() -> setAll!(plan.second; pre = v))
    @test err isa PlanErrors
    @test occursin("copy", errtext(err))
    @test plan.first.pre === v
    @test plan.second.pre !== v
    @test pathto(v) == "first.pre"
    err = caught(() -> setAll!(plan; second = (; pre = v)))
    @test err isa PlanErrors
    @test occursin("copy", errtext(err))
    @test plan.first.pre !== plan.second.pre
    @test pathto(v) == "first.pre"
    # At its current place it is accepted
    setAll!(plan.first; pre = v)
    @test plan.first.pre === v
    @test AbstractTrees.parent(v) === plan.first
  end

  @testset "An ancestor as a value" begin
    plan = RecoPlan(PtTwoStep; first = RecoPlan(PtTwoStep), second = RecoPlan(PtTwoStep))
    err = caught(() -> setAll!(plan.first; second = plan))
    @test err isa PlanErrors
    err = caught(() -> plan.first.second = plan)
    @test err isa PlanError
    @test ismissing(plan.first.second)
    @test isnothing(AbstractTrees.parent(plan))
  end

  @testset "One plan used twice" begin
    s = RecoPlan(PtSolver)
    steps = RecoPlan(PtSteps)
    err = caught(() -> steps.steps = [s, s])
    @test err isa PlanError
    @test occursin("copy", errtext(err))
    @test isnothing(AbstractTrees.parent(s))

    s = RecoPlan(PtSolver)
    err = caught(() -> RecoPlan(PtTwoStep; first = s, second = s))
    @test err isa PlanErrors
    @test occursin("copy", errtext(err))
    @test isnothing(AbstractTrees.parent(s))

    s = RecoPlan(PtSolver)
    plan = RecoPlan(PtTwoStep)
    err = caught(() -> setAll!(plan; first = s, second = s))
    @test err isa PlanErrors
    @test occursin("copy", errtext(err))
    @test ismissing(plan.first) && ismissing(plan.second)
    @test isnothing(AbstractTrees.parent(s))
  end

  @testset "The given plan is the one inserted" begin
    # The first property `first` (PtPair.first::AbstractTestParameters) rejects an algorithm plan, the second takes it
    pair = RecoPlan(PtPair; first = RecoPlan(PtSolver), second = RecoPlan(PtHolder))
    given = pt_plan()
    setAll!(pair; first = given)
    @test pair.first isa RecoPlan{PtSolver}
    @test pair.second.first === given
    @test AbstractTrees.parent(given) === pair.second
  end

  @testset "Path listeners are called once on replacement" begin
    plan = pt_twostep()
    calls = Any[]
    on(x -> push!(calls, x), plan, "first.scale")
    newfirst = pt_plan(frames = collect(1:4))
    newfirst.scale = missing
    link!(pt_countf, newfirst, :scale, newfirst.pre, :frames)
    plan.first = newfirst
    @test calls == [4.0]
    # A plain property for comparison
    empty!(calls)
    plan.first = pt_plan()
    @test calls == [2.0]
  end
end
