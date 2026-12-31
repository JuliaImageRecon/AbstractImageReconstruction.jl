@testset "Plan paths" begin
  steps_value() = PtSteps(steps = AbstractTestParameters[PtSolver(iterations = 1), PtPre(frames = [1, 2])], label = "x")

  @testset "getpath" begin
    plan = pt_twostep()
    # Algorithms have no extra level
    @test getpath(plan, "first.solver.iterations") == 2
    @test getpath(plan, "second.scale") == 0.5
    @test getpath(plan, [:first, :solver, :iterations]) == 2
    @test getpath(plan, [:second, :pre, :frames]) == [1]
    @test getpath(plan, "first") === plan.first
    @test getpath(plan, [:first, :pre]) === plan.first.pre
    @test getpath(plan.first, "pre.frames") == [1, 2, 3]
    @test getpath(plan, "scale") == 1.0
    @test getpath(plan, [:scale]) == 1.0
    # A missing value
    plan.first.pre.numAverages = missing
    @test ismissing(getpath(plan, "first.pre.numAverages"))
  end

  @testset "setpath!" begin
    plan = pt_twostep()
    setpath!(plan, "first.solver.iterations", 7)
    @test plan.first.solver.iterations == 7
    setpath!(plan, [:second, :pre, :frames], [4, 5])
    @test plan.second.pre.frames == [4, 5]
    # Conversion and type check as for setproperty!
    setpath!(plan, "second.scale", 3)
    @test plan.second.scale === 3.0
    err = caught(() -> setpath!(plan, "second.scale", "x"))
    @test err isa PlanError
    @test string(err.path) == "second.scale"
    @test plan.second.scale === 3.0
    # Replacing a subtree
    setpath!(plan, "first.pre", RecoPlan(PtPre; numAverages = 4))
    @test plan.first.pre.numAverages == 4
    @test AbstractTrees.parent(plan.first.pre) === plan.first
    # Missing removes the value
    setpath!(plan, "first.pre.numAverages", missing)
    @test ismissing(plan.first.pre, :numAverages)
    algo = build(plan)
    @test algo.first.solver.iterations == 7
    @test algo.second.scale == 3.0
  end

  @testset "pathto" begin
    plan = pt_twostep()
    @test pathto(plan.first) == "first"
    @test pathto(plan.first.pre) == "first.pre"
    @test pathto(plan.second.solver) == "second.solver"
    @test pathto(plan) == ""
    @test pathto(plan.first.pre) isa String
    @test getpath(plan, pathto(plan.second.solver)) === plan.second.solver

    steps = toPlan(steps_value())
    @test pathto(steps.steps[2]) == "steps[2]"
    holder = RecoPlan(PtPair; first = steps, second = RecoPlan(PtSolver))
    @test pathto(steps.steps[1]) == "first.steps[1]"
  end

  @testset "Vectors of parameters" begin
    plan = toPlan(steps_value())
    @test plan.steps isa AbstractVector
    @test plan.steps[1] isa RecoPlan{PtSolver}
    @test plan.steps[2] isa RecoPlan{PtPre}
    @test AbstractTrees.parent(plan.steps[1]) === plan
    @test AbstractTrees.parent(plan.steps[2]) === plan
    @test any(c -> c === plan.steps[1], children(plan))
    @test any(c -> c === plan.steps[2], children(plan))
    @test plan.label == "x"

    # Paths index entries
    @test getpath(plan, "steps[1].iterations") == 1
    @test getpath(plan, "steps[2].frames") == [1, 2]
    @test getpath(plan, [:steps, 2, :frames]) == [1, 2]
    @test getpath(plan, "steps[2]") === plan.steps[2]
    setpath!(plan, "steps[1].iterations", 4)
    @test plan.steps[1].iterations == 4
    setpath!(plan, [:steps, 2, :numAverages], 3)
    @test plan.steps[2].numAverages == 3

    # build
    built = build(plan)
    @test built.steps[1] == PtSolver(iterations = 4)
    @test built.steps[2].frames == [1, 2]
    @test built.steps[2].numAverages == 3

    # Setting a vector of plans gives them a parent
    entries = [RecoPlan(PtSolver; iterations = 8), RecoPlan(PtSolver; reg = 0.5)]
    plan.steps = entries
    @test all(e -> AbstractTrees.parent(e) === plan, plan.steps)
    @test pathto(plan.steps[2]) == "steps[2]"
    @test build(plan).steps[2].reg == 0.5

    # Keywords reach the entries
    setAll!(plan; iterations = 11)
    @test plan.steps[1].iterations == 11
    @test plan.steps[2].iterations == 11

    # copy
    plan_copy = copy(plan)
    @test plan_copy.steps[1] !== plan.steps[1]
    @test AbstractTrees.parent(plan_copy.steps[1]) === plan_copy
    plan_copy.steps[1].iterations = 1
    @test plan.steps[1].iterations == 11

    # Sweeps over properties of entries
    plans = collect(PlanSweep(plan.steps[2], :iterations, [1, 2, 3]))
    @test [p.steps[2].iterations for p in plans] == [1, 2, 3]
    @test all(p -> p.steps[1].iterations == 11, plans)
    @test plan.steps[2].iterations == 11

    # Links with sources and targets in entries
    plan.steps[2].iterations = missing
    link!(pt_double, plan.steps[2], :iterations, plan.steps[1], :iterations)
    @test plan.steps[2].iterations == 22
    plan.steps[1].iterations = 3
    @test plan.steps[2].iterations == 6
    @test build(plan).steps[2].iterations == 6
    plan_copy = copy(plan)
    plan_copy.steps[1].iterations = 5
    @test plan_copy.steps[2].iterations == 10

    # Nested in an algorithm
    algo_plan = RecoPlan(PtAlgo; pre = RecoPlan(PtPre), solver = toPlan(steps_value()))
    @test getpath(algo_plan, "solver.steps[1].iterations") == 1
    @test pathto(algo_plan.solver.steps[2]) == "solver.steps[2]"
  end

  @testset "Invalid paths" begin
    plan = pt_twostep()
    err = caught(() -> getpath(plan, "first.solvr.iterations"))
    @test err isa PlanError
    @test occursin("solvr", errtext(err))
    @test hasname(err, :pre) && hasname(err, :solver) && hasname(err, :scale)
    @test !occursin("iterations", string(err.path))

    err = caught(() -> setpath!(plan, [:first, :solver, :iteration], 3))
    @test err isa PlanError
    @test occursin("iteration", errtext(err))
    @test hasname(err, :iterations) && hasname(err, :reg)
    @test plan.first.solver.iterations == 2

    # Through a value that is not a plan
    err = caught(() -> getpath(plan, "first.scale.value"))
    @test err isa PlanError
    @test occursin("value", errtext(err))

    # Through a missing subplan
    plan.second = missing
    @test caught(() -> getpath(plan, "second.scale")) isa PlanError

    # Indices
    steps = toPlan(steps_value())
    @test caught(() -> getpath(steps, "steps[3].iterations")) isa PlanError
    @test caught(() -> getpath(steps, [:steps, 0, :iterations])) isa PlanError
    @test caught(() -> getpath(steps, "label[1]")) isa PlanError
    @test caught(() -> getpath(steps, "steps[1].frames")) isa PlanError
    @test caught(() -> on(identity, steps, "steps[1].doesntExist")) isa PlanError
  end

  @testset "Observing by path" begin
    plan = pt_twostep()
    by_path = Any[]
    direct = Any[]
    on(x -> push!(by_path, x), plan, "first.pre.frames")
    on(x -> push!(direct, x), plan.first.pre, :frames)
    plan.first.pre.frames = [9]
    @test by_path[end] == [9]
    @test direct[end] == [9]

    # A replaced subtree: the path listener follows, the direct one stays with its Observable
    old_pre = plan.first.pre
    empty!(direct)
    plan.first.pre = RecoPlan(PtPre; frames = [1])
    # The replacement notifies the path listener with the new value
    @test by_path[end] == [1]
    @test isempty(direct)
    empty!(by_path)
    plan.first.pre.frames = [7, 8]
    @test by_path == [[7, 8]]
    @test isempty(direct)
    old_pre.frames = [5]
    @test by_path == [[7, 8]]
    @test direct == [[5]]

    # A subtree higher up and a vector path
    vec_path = Any[]
    on(x -> push!(vec_path, x), plan, [:first, :pre, :numAverages])
    replaced = Any[]
    on(x -> push!(replaced, x), plan, :first)
    plan.first = pt_plan()
    @test replaced[end] === plan.first
    @test by_path[end] == [1, 2, 3]
    @test vec_path[end] == 1
    empty!(by_path)
    empty!(vec_path)
    plan.first.pre.frames = [3]
    plan.first.pre.numAverages = 6
    @test by_path == [[3]]
    @test vec_path == [6]

    # A path observer sees derived changes
    plan.first.pre.numAverages = missing
    link!(pt_count, plan.first.pre, :numAverages, plan.first.pre, :frames)
    plan.first.pre.frames = [1, 2, 3, 4]
    @test vec_path[end] == 4

    # Entries of vectors
    steps = toPlan(steps_value())
    seen = Any[]
    on(x -> push!(seen, x), steps, "steps[1].iterations")
    steps.steps = [RecoPlan(PtSolver), RecoPlan(PtPre)]
    empty!(seen)
    steps.steps[1].iterations = 12
    @test seen == [12]

    # Observers by path are not copied
    plan_copy = copy(plan)
    n = length(by_path)
    plan_copy.first.pre.frames = [42]
    @test length(by_path) == n
  end
end
