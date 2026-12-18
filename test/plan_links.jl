@testset "Plan links" begin
  # A plan whose scale is derived from the number of frames
  function linked_plan(f = pt_countf; frames = collect(1:3))
    plan = pt_plan(frames = frames)
    plan.scale = missing
    link!(f, plan, :scale, plan.pre, :frames)
    return plan
  end

  @testset "One source" begin
    plan = linked_plan()
    @test isderived(plan, :scale)
    @test plan.scale == 3.0
    plan.pre.frames = collect(1:5)
    @test plan.scale == 5.0
    # The link is not the value
    @test plan.scale isa Float64
    @test plan[:scale][] == 5.0
    # build uses the derived value
    @test build(plan).scale == 5.0
    @test reconstruct(build(plan), 2.0) == 10.0
  end

  @testset "Conversion of derived values" begin
    # pt_count returns an Int64, scale is a Float64
    plan = linked_plan(pt_count)
    @test plan.scale === 3.0
    plan.pre.frames = [1]
    @test plan.scale === 1.0
    @test build(plan).scale === 1.0
  end

  @testset "Several sources" begin
    plan = pt_plan(frames = collect(1:3))
    plan.scale = missing
    plan.pre.numAverages = 2
    link!(pt_product, plan, :scale, (plan.pre, :frames), (plan.pre, :numAverages))
    @test isderived(plan, :scale)
    @test plan.scale == 6.0
    plan.pre.numAverages = 3
    @test plan.scale == 9.0
    plan.pre.frames = [1]
    @test plan.scale == 3.0
    # One missing source makes the value missing
    plan.pre.numAverages = missing
    @test ismissing(plan.scale)
    plan.pre.numAverages = 4
    @test plan.scale == 4.0

    # Sources in different subplans
    two = pt_twostep()
    two.scale = missing
    link!(pt_product, two, :scale, (two.first.pre, :frames), (two.second.solver, :iterations))
    @test two.scale == 3.0 * 5
    two.second.solver.iterations = 1
    @test two.scale == 3.0
    @test build(two).scale == 3.0
  end

  @testset "Subtree with a source replaced" begin
    plan = linked_plan()
    plan.pre = RecoPlan(PtPre; frames = collect(1:7))
    @test plan.scale == 7.0
    # The link follows the new subtree
    plan.pre.frames = [1, 2]
    @test plan.scale == 2.0
    plan.pre = toPlan(PtPre(frames = [4]))
    @test plan.scale == 1.0
    @test build(plan).scale == 1.0

    # A subtree above the source
    two = pt_twostep()
    two.scale = missing
    link!(pt_countf, two, :scale, two.first.pre, :frames)
    @test two.scale == 3.0
    two.first = pt_plan(frames = collect(1:8))
    @test two.scale == 8.0
    two.first.pre.frames = [1]
    @test two.scale == 1.0
  end

  @testset "Target set to missing" begin
    plan = linked_plan()
    plan.scale = 0.5
    plan.pre.frames = collect(1:4)
    @test plan.scale == 0.5
    plan.scale = missing
    @test isderived(plan, :scale)
    @test plan.scale == 4.0
  end

  @testset "Set targets are untouched" begin
    plan = pt_plan(frames = collect(1:3))
    calls = Ref(0)
    on(_ -> calls[] += 1, plan, :scale)
    # Linking a set target keeps its value
    link!(pt_countf, plan, :scale, plan.pre, :frames)
    @test plan.scale == 2.0
    @test !isderived(plan, :scale)
    plan.pre.frames = collect(1:10)
    @test plan.scale == 2.0
    @test calls[] == 0
    @test build(plan).scale == 2.0
  end

  @testset "Missing and nonexistent sources" begin
    plan = linked_plan()
    plan.pre.frames = missing
    @test ismissing(plan.scale)
    @test isderived(plan, :scale)
    # build leaves the property out
    @test build(plan).scale == 1.0
    plan.pre.frames = [1, 2]
    @test plan.scale == 2.0

    # The source exists but is missing
    plan.pre = RecoPlan(PtPre)
    @test ismissing(plan.scale)
    missing_source = plantext(plan)

    # The plan holding the source is missing: the source does not exist
    plan.pre = missing
    @test ismissing(plan.scale)
    @test isderived(plan, :scale)
    @test propline(plantext(plan), "scale") != propline(missing_source, "scale")
    @test occursin("frames", plantext(plan))

    # The source does not exist in the plan that replaced its subtree; printing marks it
    plan.pre = RecoPlan(PtSolver)
    @test ismissing(plan.scale)
    nonexistent = plantext(plan)
    @test propline(nonexistent, "scale") != propline(missing_source, "scale")
    @test occursin("frames", nonexistent)

    # A source that exists again derives again
    plan.pre = RecoPlan(PtPre; frames = [1])
    @test plan.scale == 1.0
  end

  @testset "Errors of the link function" begin
    # Deriving is atomic: the source keeps its value, the target its derived value
    for fn in (pt_limited, pt_limited_string)
      plan = pt_plan(frames = collect(1:3))
      plan.scale = missing
      link!(fn, plan, :scale, plan.pre, :frames)
      @test plan.scale == 3.0
      seen = Any[]
      on(x -> push!(seen, x), plan, :scale)
      err = caught(() -> plan.pre.frames = collect(1:5))
      @test err isa PlanError
      @test occursin("scale", errtext(err))
      @test occursin("frames", errtext(err))
      @test string(err.path) == "scale"
      @test hasname(err, "pre.frames") || hasname(err, :frames)
      @test plan.pre.frames == collect(1:3)
      @test plan.scale == 3.0
      @test isempty(seen)
      # Also through setpath!, keywords and a replaced subtree
      @test caught(() -> setpath!(plan, "pre.frames", collect(1:4))) isa PlanError
      @test caught(() -> setAll!(plan; frames = collect(1:4))) isa PlanError
      @test caught(() -> plan.pre = RecoPlan(PtPre; frames = collect(1:4))) isa PlanError
      @test plan.pre.frames == collect(1:3)
      @test plan.scale == 3.0
      # Values the function accepts still derive
      plan.pre.frames = [1]
      @test plan.scale == 1.0
      @test build(plan).scale == 1.0
    end

    # In link! when the value is computed at once
    plan = pt_plan(frames = collect(1:3))
    plan.scale = missing
    err = caught(() -> link!(pt_throws, plan, :scale, plan.pre, :frames))
    @test err isa PlanError
    @test occursin("scale", errtext(err))
    @test occursin("frames", errtext(err))
    @test caught(() -> link!(pt_string, plan, :scale, plan.pre, :frames)) isa PlanError

    # Several sources are all named
    plan = pt_plan(frames = collect(1:3))
    plan.scale = missing
    link!((a, b) -> b > 3 ? error("fails") : Float64(a * b), plan, :scale, (plan.pre, :numAverages),
      (plan.solver, :iterations))
    @test plan.scale == 2.0
    err = caught(() -> plan.solver.iterations = 4)
    @test err isa PlanError
    @test occursin("numAverages", errtext(err))
    @test occursin("iterations", errtext(err))
    @test plan.solver.iterations == 2
  end

  @testset "Errors of link!" begin
    plan = pt_plan()
    @test caught(() -> link!(pt_countf, plan, :doesntExist, plan.pre, :frames)) isa PlanError

    # Direct cycle
    err = caught(() -> link!(pt_identity, plan, :scale, plan, :scale))
    @test err isa PlanError
    @test occursin("scale", errtext(err))
    @test !isderived(plan, :scale)

    # Indirect cycles
    two = pt_twostep()
    link!(pt_identity, two.first, :scale, two.second, :scale)
    err = caught(() -> link!(pt_identity, two.second, :scale, two.first, :scale))
    @test err isa PlanError
    @test occursin("scale", errtext(err))
    two.first.scale = 3.0
    @test two.second.scale == 0.5

    three = pt_twostep()
    link!(pt_identity, three.first, :scale, three.second, :scale)
    link!(pt_identity, three.second, :scale, three, :scale)
    @test caught(() -> link!(pt_identity, three, :scale, three.first, :scale)) isa PlanError
    # Through several sources
    @test caught(() -> link!((a, b) -> a, three, :scale, (three.first.pre, :frames), (three.first, :scale))) isa
          PlanError
  end

  @testset "Chains of links" begin
    two = pt_twostep()
    two.first.scale = missing
    two.second.scale = missing
    link!(pt_double, two.first, :scale, two.second, :scale)
    link!(pt_countf, two.second, :scale, two.second.pre, :frames)
    @test two.second.scale == 1.0
    @test two.first.scale == 2.0
    two.second.pre.frames = collect(1:3)
    @test two.second.scale == 3.0
    @test two.first.scale == 6.0
    algo = build(two)
    @test algo.first.scale == 6.0
    @test algo.second.scale == 3.0
    # A set value in the middle is a source like any other
    two.second.scale = 0.25
    @test two.first.scale == 0.5
  end

  @testset "unlink!" begin
    plan = linked_plan()
    calls = Ref(0)
    on(_ -> calls[] += 1, plan.pre, :frames)
    unlink!(plan, :scale)
    @test !isderived(plan, :scale)
    @test ismissing(plan, :scale)
    plan.pre.frames = collect(1:9)
    @test ismissing(plan.scale)
    @test build(plan).scale == 1.0
    # Other listeners of the source stay
    @test calls[] == 1
    # A set value stays when unlinked
    plan = pt_plan()
    link!(pt_countf, plan, :scale, plan.pre, :frames)
    unlink!(plan, :scale)
    @test plan.scale == 2.0
  end

  @testset "Observables fire for derived changes" begin
    plan = linked_plan()
    seen = Any[]
    on(x -> push!(seen, x), plan, :scale)
    plan.pre.frames = collect(1:4)
    @test seen[end] == 4.0
    plan.pre = RecoPlan(PtPre; frames = [1, 2])
    @test seen[end] == 2.0
    plan.scale = 7.0
    @test seen[end] == 7.0
    plan.scale = missing
    @test seen[end] == 2.0
    plan.pre.frames = missing
    @test ismissing(seen[end])
  end

  @testset "Links survive copy" begin
    plan = linked_plan()
    plan_copy = copy(plan)
    @test isderived(plan_copy, :scale)
    plan_copy.pre.frames = collect(1:6)
    @test plan_copy.scale == 6.0
    @test plan.scale == 3.0
    plan.pre.frames = [1]
    @test plan.scale == 1.0
    @test plan_copy.scale == 6.0
    @test build(plan_copy).scale == 6.0
    # The copy of a copy
    plan_copy2 = copy(plan_copy)
    plan_copy2.pre = RecoPlan(PtPre; frames = collect(1:2))
    @test plan_copy2.scale == 2.0
  end

  @testset "Links in sweeps" begin
    plan = linked_plan()
    sweep = PlanSweep(plan.pre, :frames, [[1], collect(1:2), collect(1:4)])
    plans = collect(sweep)
    @test [p.scale for p in plans] == [1.0, 2.0, 4.0]
    @test all(p -> isderived(p, :scale), plans)
    @test [build(p).scale for p in plans] == [1.0, 2.0, 4.0]
    @test plan.scale == 3.0

    # Sweeping the target sets it
    target_sweep = PlanSweep(plan, :scale, [0.5, 0.25])
    plans = collect(target_sweep)
    @test [p.scale for p in plans] == [0.5, 0.25]
    @test !any(p -> isderived(p, :scale), plans)

    # Product of sweeps
    product_plans = collect(Iterators.product(PlanSweep(plan.pre, :frames, [[1], collect(1:3)]),
      PlanSweep(plan.solver, :iterations, [1, 2])))
    @test sort([p.scale for p in product_plans]) == [1.0, 1.0, 3.0, 3.0]
  end

  @testset "Links in a plan that becomes part of another tree" begin
    # Link inside the subtree
    inner = pt_plan(frames = collect(1:3))
    inner.scale = missing
    link!(pt_countf, inner, :scale, inner.pre, :frames)
    outer = RecoPlan(PtTwoStep)
    outer.first = inner
    outer.second = pt_plan()
    @test AbstractTrees.parent(inner) === outer
    @test outer.first.scale == 3.0
    outer.first.pre.frames = collect(1:5)
    @test outer.first.scale == 5.0
    @test build(outer).first.scale == 5.0
    outer_copy = copy(outer)
    outer_copy.first.pre.frames = [1]
    @test outer_copy.first.scale == 1.0

    # A source outside the subtree: the path goes up through the parents, then down
    two = pt_twostep()
    two.first.scale = missing
    link!(pt_double, two.first, :scale, two.second, :scale)
    @test two.first.scale == 1.0
    moved = copy(two.first)
    @test AbstractTrees.parent(moved) === nothing
    @test isderived(moved, :scale)
    @test ismissing(moved.scale)
    other = RecoPlan(PtTwoStep)
    other.second = pt_plan(scale = 4.0)
    other.first = moved
    @test moved.scale == 8.0
    other.second.scale = 3.0
    @test moved.scale == 6.0
    @test build(other).first.scale == 6.0
  end

  @testset "A plan with a parent elsewhere" begin
    two = pt_twostep()
    other = RecoPlan(PtTwoStep)
    err = caught(() -> other.first = two.first)
    @test err isa PlanError
    @test occursin("copy", errtext(err))
    @test ismissing(other.first)
    @test AbstractTrees.parent(two.first) === two
    @test caught(() -> two.second = two.first) isa PlanError
    @test caught(() -> setAll!(other; first = two.first)) isa PlanError
    other.first = copy(two.first)
    @test AbstractTrees.parent(other.first) === other
  end

  @testset "savePlan of a plan with links" begin
    plan = linked_plan()
    err = caught(() -> savePlan(IOBuffer(), plan))
    @test err isa ArgumentError
    @test occursin("scale", sprint(showerror, err))
    # Also a link in a subplan
    two = pt_twostep()
    link!(pt_count, two.first.solver, :iterations, two.first.pre, :frames)
    err = caught(() -> savePlan(IOBuffer(), two))
    @test err isa ArgumentError
    @test occursin("iterations", sprint(showerror, err))
    # Without links saving works
    unlink!(two.first.solver, :iterations)
    @test isnothing(caught(() -> savePlan(IOBuffer(), two)))
  end
end
