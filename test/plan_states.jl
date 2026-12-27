@testset "Plan states" begin
  @testset "Interface" begin
    @test PlanError <: Exception
    @test :PlanError in names(AbstractImageReconstruction)
    for name in (:LinkedPropertyListener, :AbstractPlanListener)
      @test !isdefined(AbstractImageReconstruction, name)
    end
    @test !isfile(joinpath(pkgdir(AbstractImageReconstruction), "src", "RecoPlans", "Listeners.jl"))
    @test !isfile(joinpath(pkgdir(AbstractImageReconstruction), "src", "RecoPlans", "LinkedPropertyListener.jl"))
    if VERSION >= v"1.11"
      for name in (:PlanError, :link!, :unlink!, :isderived, :getpath, :setpath!, :pathto, :fielddoc, :setAll!,
                   :clear!)
        @test Base.ispublic(AbstractImageReconstruction, name)
      end
    end
    @test all(name -> hasfield(PlanError, name), (:path, :cause, :names))
  end

  @testset "Three states" begin
    plan = RecoPlan(PtAlgo)
    plan.pre = RecoPlan(PtPre)
    plan.solver = RecoPlan(PtSolver)

    # Missing: no value, no link
    @test ismissing(plan, :scale)
    @test !isderived(plan, :scale)
    @test ismissing(plan.scale)

    # Derived: a link computes the value
    plan.pre.frames = collect(1:4)
    link!(pt_countf, plan, :scale, plan.pre, :frames)
    @test !ismissing(plan, :scale)
    @test isderived(plan, :scale)
    @test plan.scale == 4.0

    # Set: a value given by the user wins over the link
    plan.scale = 0.5
    @test !ismissing(plan, :scale)
    @test !isderived(plan, :scale)
    @test plan.scale == 0.5
    plan.pre.frames = collect(1:2)
    @test plan.scale == 0.5

    # Setting to missing removes the set value; with a link the property is derived again
    plan.scale = missing
    @test isderived(plan, :scale)
    @test plan.scale == 2.0

    # Without a link setting to missing makes it missing
    unlink!(plan, :scale)
    @test !isderived(plan, :scale)
    @test ismissing(plan, :scale)
    plan.scale = 3.0
    plan.scale = missing
    @test ismissing(plan, :scale)
    @test !isderived(plan, :scale)

    # Set properties of the other kinds
    @test !ismissing(plan, :pre)
    @test !isderived(plan, :pre)
    @test ismissing(plan.solver, :iterations)
    plan.solver.iterations = 3
    @test !ismissing(plan.solver, :iterations)
  end

  @testset "Missing properties use the defaults of the constructor" begin
    plan = RecoPlan(PtAlgo; pre = RecoPlan(PtPre), solver = RecoPlan(PtSolver))
    algo = build(plan)
    @test algo.scale == 1.0
    @test algo.solver.iterations == 10
    @test algo.pre.frames == Int64[]
  end

  @testset "Properties in the order of the fields" begin
    @test collect(propertynames(RecoPlan(PtAlgo))) == [:pre, :solver, :scale]
    @test collect(propertynames(RecoPlan(PtPre))) == [:frames, :numAverages]
    @test collect(propertynames(RecoPlan(PtFilter))) == [:angles, :filter]
    @test collect(propertynames(RecoPlan(PtTwoStep))) == [:first, :second, :scale]
    text = plantext(RecoPlan(PtAlgo))
    @test findfirst("pre", text) < findfirst("solver", text) < findfirst("scale", text)
  end

  @testset "Errors while setting" begin
    plan = pt_plan()
    err = caught(() -> plan.scale = "Test")
    @test err isa PlanError
    @test plan.scale == 2.0
    @test occursin("scale", string(err.path))
    @test occursin("scale", errtext(err))

    # The path starts at the root
    err = caught(() -> plan.pre.numAverages = "x")
    @test err isa PlanError
    @test string(err.path) == "pre.numAverages"
    @test plan.pre.numAverages == 1

    # A property that does not exist names the available ones
    err = caught(() -> plan.doesntExist = 42)
    @test err isa PlanError
    @test occursin("doesntExist", errtext(err))
    @test hasname(err, :pre) && hasname(err, :solver) && hasname(err, :scale)

    # A subplan of the wrong type
    err = caught(() -> plan.pre = RecoPlan(PtTwoStep))
    @test err isa PlanError
    @test plan.pre isa RecoPlan{PtPre}

    # A cause is an exception or a message
    err = caught(() -> plan.solver.iterations = 2.5)
    @test err isa PlanError
    @test err.cause isa Union{Exception, AbstractString}
  end

  @testset "Errors while building" begin
    # A required property without a value
    plan = RecoPlan(PtFilter)
    err = caught(() -> build(plan))
    @test err isa PlanErrors
    @test occursin("angles", errtext(err))

    # In a subplan the path starts at the root
    outer = RecoPlan(PtPair; first = RecoPlan(PtSolver), second = RecoPlan(PtFilter))
    err = caught(() -> build(outer))
    @test err isa PlanErrors
    @test only(err.errors).path == "second.angles"
  end

  @testset "Collected errors" begin
    # A single failed check throws its own exception, several a ValidationError with the fields
    @test caught(() -> PtChecked(size = (0, 1))) isa AssertionError
    @test caught(() -> PtChecked(fov = (1, 1), spacing = (1, 1))) isa ArgumentError
    err = caught(() -> PtChecked(size = (0, 1), fov = (1,)))
    @test err isa AIR.ValidationError
    @test first.(err.failures) == [[:size], [:fov]]
    @test occursin("`fov`: fov needs a length per axis", errtext(err))
    # Other exceptions of a check are thrown, but not if they can follow from a failed one
    @test caught(() -> PtChecked(size = nothing)) isa MethodError
    err = caught(() -> PtChecked(size = (0, 1), fov = 1:0, spacing = 1))
    @test length(err.failures) == 3

    # All errors of the tree with their paths; no algorithm is constructed
    checked() = RecoPlan(PtChecked; size = (0, 1), fov = (1, 1), spacing = (1, 1))
    plan = RecoPlan(PtCheckedAlgo; steps = [RecoPlan(PtCustomChecked; iterations = 0), RecoPlan(PtCustomChecked)],
                    inner = RecoPlan(PtCheckedAlgo; required = 1), grid = checked())
    PT_STATES[] = 0
    err = caught(() -> build(plan))
    @test err isa PlanErrors
    @test [e.path for e in err.errors] == ["steps[1].iterations", "grid.size", "grid", "required"]
    @test err.errors[3].names == ["grid.fov", "grid.spacing"]
    @test PT_STATES[] == 0
    @test occursin("4 errors", errtext(err)) && occursin("`grid.size`: size must be positive", errtext(err))

    # A single failed check has the path of its field too
    plan = RecoPlan(PtChecked; size = (0, 1))
    @test only(caught(() -> build(plan)).errors).path == "size"
    @test only(caught(() -> build(RecoPlan(PtCustomChecked; iterations = 0))).errors).path == "iterations"
    plan.size = (1, 1)
    @test build(plan) isa PtChecked

    # All wrong keywords
    plan = pt_plan()
    err = caught(() -> setAll!(plan; scale = "x", iterations = "y", numAverages = 3))
    @test [e.path for e in err.errors] == ["scale", "solver.iterations"]
    @test plan.pre.numAverages == 1
  end

  @testset "clear!" begin
    plan = pt_plan()
    obs = plan.pre[:frames]
    calls = Ref(0)
    seen = Any[]
    listener = on(_ -> calls[] += 1, plan.pre, :frames)
    on(x -> push!(seen, x), plan.solver, :iterations)
    link!(pt_countf, plan, :scale, plan.pre, :frames)
    @test plan.scale == 2.0 # set by toPlan

    clear!(plan)
    @test plan.pre isa RecoPlan{PtPre}
    @test ismissing(plan.pre, :frames)
    @test ismissing(plan.solver, :iterations)
    # Listeners are notified with missing
    @test calls[] >= 1
    @test length(seen) == 1 && ismissing(seen[1])
    # The link stays, the set value of the target is removed; the source is missing
    @test ismissing(plan.scale)
    @test isderived(plan, :scale)
    # Observables and their listeners stay
    @test plan.pre[:frames] === obs
    calls[] = 0
    plan.pre.frames = collect(1:5)
    @test calls[] == 1
    @test plan.scale == 5.0
    @test isderived(plan, :scale)

    # Subplans are removed when not preserved
    clear!(plan, false)
    @test ismissing(plan.pre)
    @test ismissing(plan, :pre)
  end

  @testset "copy" begin
    plan = pt_twostep()
    link!(pt_countf, plan.second, :scale, plan.second.pre, :frames)
    plan.second.scale = missing
    calls = Ref(0)
    on(_ -> calls[] += 1, plan.first, :scale)
    on(_ -> calls[] += 1, plan.second, :scale)
    on(_ -> calls[] += 1, plan.second.pre, :frames)

    plan_copy = copy(plan)
    @test plan_copy.first.scale == plan.first.scale
    @test plan_copy.first.pre !== plan.first.pre
    @test AbstractTrees.parent(plan_copy.second.pre) === plan_copy.second
    # Links are copied
    @test isderived(plan_copy.second, :scale)
    @test plan_copy.second.scale == 1.0
    plan_copy.second.pre.frames = collect(1:6)
    @test plan_copy.second.scale == 6.0
    @test plan.second.scale == 1.0
    # Listeners are not copied
    plan_copy.first.scale = 9.0
    @test calls[] == 0
    @test isempty(plan_copy.first[:scale].listeners)
    @test plan_copy.first[:scale] !== plan.first[:scale]
    # The plan store is shared
    @test AIR.cachestore(plan_copy) === AIR.cachestore(plan)
    # The original still derives
    plan.second.pre.frames = collect(1:3)
    @test plan.second.scale == 3.0
    @test plan_copy.second.scale == 6.0
  end

  @testset "Printing" begin
    @testset "Defaults" begin
      plan = RecoPlan(PtSolver)
      text = plantext(plan)
      @test occursin("10", propline(text, "iterations"))
      @test occursin("0.1", propline(text, "reg"))
      # A default is shown in a muted form, unlike a set value
      colored = plantext(plan; color = true)
      plan.iterations = 10
      @test propline(plantext(plan; color = true), "iterations") != propline(colored, "iterations")
      @test occursin("10", propline(plantext(plan), "iterations"))
      # Defaults of algorithm fields
      @test occursin("1.0", propline(plantext(RecoPlan(PtAlgo)), "scale"))
    end

    @testset "Required properties" begin
      text = plantext(RecoPlan(PtFilter))
      @test occursin(r"requir|missing"i, propline(text, "angles"))
      @test !occursin(r"requir"i, propline(text, "filter"))
      text = plantext(RecoPlan(PtFilter; angles = [0.0, 1.0]))
      @test !occursin(r"requir"i, propline(text, "angles"))
    end

    @testset "Derived properties" begin
      derived = pt_plan(frames = collect(1:4))
      derived.scale = missing
      link!(pt_countf, derived, :scale, derived.pre, :frames)
      set = pt_plan(frames = collect(1:4))
      set.scale = 4.0
      @test derived.scale == set.scale
      @test propline(plantext(derived), "scale") != propline(plantext(set), "scale")
      @test occursin("4.0", propline(plantext(derived), "scale"))
      # Compact printing still works
      @test occursin("PtAlgo", sprint(show, derived))
    end

    @testset "Values and subplans" begin
      text = plantext(pt_twostep())
      @test occursin("PtTwoStep", text)
      @test occursin("first", text)
      @test occursin("PtPre", text)
      @test occursin("frames", text)
    end
  end

  @testset "fielddoc" begin
    plan = RecoPlan(PtAlgo; pre = RecoPlan(PtPre), solver = RecoPlan(PtSolver))
    @test occursin("Frames used for the reconstruction", string(fielddoc(plan, "pre.frames")))
    @test occursin("Frames used for the reconstruction", string(fielddoc(plan.pre, "frames")))
    @test occursin("Frames used for the reconstruction", string(fielddoc(plan, [:pre, :frames])))
    @test occursin("Number of iterations", string(fielddoc(plan, "solver.iterations")))
    @test occursin("Scaling of the result", string(fielddoc(plan, "scale")))
    @test occursin("Preprocessing parameters", string(fielddoc(plan, "pre")))
    @test isnothing(fielddoc(plan, "pre.numAverages"))
    @test isnothing(fielddoc(plan, "solver.reg"))
    chain = RecoPlan(PtChain)
    @test occursin("Preprocessing of the chain", string(fielddoc(chain, "pre")))
    @test isnothing(fielddoc(chain, "solver"))
    @test caught(() -> fielddoc(plan, "pre.nonexistent")) isa PlanError
  end
end
