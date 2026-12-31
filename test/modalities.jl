# Modalities and registries: plan names, loading by name, reconstruct with kept plans, options, testplans

# Plan files of the registry's folder
savePlan(joinpath(M4_DIR, "direct.toml"), m4_plan(scale = 1.0), M4Mod())
savePlan(joinpath(M4_DIR, "shared.toml"), m4_plan(scale = 1.0), M4Mod())
write(joinpath(M4_DIR, "notes.txt"), "not a plan")

# A parameter with the name of the keyword `cache` of `reconstruct`
@parameter struct M4CacheSolver <: AbstractM4Solver
  cache::Int64 = 3
end

m4opcalls(f) = (before = M4_OPCALLS[]; f(); M4_OPCALLS[] - before)

@testset "Modalities and registries" begin
  @testset "Registry" begin
    @test AIR.registry(M4Mod()) === M4_REGISTRY
    @test M4_REGISTRY isa AIR.PlanRegistry
    names = AIR.RecoPlans(M4Mod())
    @test issetequal(names, ["direct", "shared"])
    @test all(n -> n isa AbstractString, names)
    # A registry without paths
    @test isempty(AIR.RecoPlans(M4BaseMod()))
  end

  @testset "Loading by name and by path" begin
    plan = RecoPlan(M4Mod(), "direct")
    @test plan isa RecoPlan{M4Algo}
    @test plan.scale == 1.0
    @test plan.pre.frames == [1, 2, 3]
    file = joinpath(M4_DIR, "direct.toml")
    byfile = RecoPlan(M4Mod(), file)
    @test savetext(byfile) == savetext(plan)
    # A file outside the registry's paths
    other = joinpath(mktempdir(), "elsewhere.toml")
    savePlan(other, m4_plan(scale = 7.0), M4Mod())
    @test RecoPlan(M4Mod(), other).scale == 7.0
    # Each call loads a plan of its own
    @test RecoPlan(M4Mod(), "direct") !== RecoPlan(M4Mod(), "direct")
    # An unknown name
    err = caught(() -> RecoPlan(M4Mod(), "nosuchplan"))
    @test err isa Exception
    @test occursin("nosuchplan", errtext(err))
  end

  @testset "Keywords" begin
    plan = RecoPlan(M4Mod(), "direct"; scale = 3.0, frames = [4, 5])
    @test plan.scale == 3.0
    @test plan.pre.frames == [4, 5]
    # Nested keywords and keywords that reach into subplans
    plan = RecoPlan(M4Mod(), "direct"; solver = (; iterations = 8))
    @test plan.solver.iterations == 8
    plan = RecoPlan(M4Mod(), "direct"; iterations = 9)
    @test plan.solver.iterations == 9
    # A parameter as a keyword value replaces a subtree
    plan = RecoPlan(M4Mod(), "direct"; solver = M4SolverB(iterations = 1))
    @test plan.solver isa RecoPlan{M4SolverB}
    # Errors of keywords
    plan = @test_logs (:warn, r"`iteratoins` is skipped.*`iterations`") RecoPlan(M4Mod(), "direct"; iteratoins = 9)
    @test isequal(plan.solver.iterations, RecoPlan(M4Mod(), "direct").solver.iterations)
    @test caught(() -> RecoPlan(M4Mod(), "direct"; scale = "high")) isa PlanErrors
  end

  @testset "Order of paths" begin
    dir2 = mktempdir()
    savePlan(joinpath(dir2, "shared.toml"), m4_plan(scale = 2.0), M4Mod())
    savePlan(joinpath(dir2, "extra.toml"), m4_plan(scale = 5.0), M4Mod())
    AIR.addplans!(M4Mod(), dir2)
    @test RecoPlan(M4Mod(), "shared").scale == 2.0
    @test RecoPlan(M4Mod(), "extra").scale == 5.0
    @test RecoPlan(M4Mod(), "direct").scale == 1.0
    dir3 = mktempdir()
    savePlan(joinpath(dir3, "shared.toml"), m4_plan(scale = 3.0), M4Mod())
    AIR.addplans!(M4Mod(), dir3)
    # The last added folder first, the registry's own paths last
    @test RecoPlan(M4Mod(), "shared").scale == 3.0
    @test RecoPlan(M4Mod(), "extra").scale == 5.0
    names = AIR.RecoPlans(M4Mod())
    @test issetequal(names, ["direct", "shared", "extra"])
    @test allunique(names)
    # Adding entries for another modality does not change this one
    AIR.addplans!(M4Named(), dir2)
    @test issetequal(AIR.RecoPlans(M4Named()), ["shared", "extra"])
    @test issetequal(AIR.RecoPlans(M4Mod()), ["direct", "shared", "extra"])
  end

  @testset "Modules" begin
    solverc = othername("M4Extra", "M4SolverC")
    dict = savedict(m4_plan())
    dict["plan"]["solver"] = Dict{String, Any}("_type" => solverc, "iterations" => 6)
    text = tomltext(dict)
    err = caught(() -> loadtext(text))
    @test err isa PlanError
    @test pathis(err, "solver") || pathis(err, "solver._type")
    plan = m4_plan()
    @test !(M4Extra.M4SolverC in AIR.options(plan, "solver"))

    AIR.addmodule!(M4Mod(), M4Extra)
    loaded = loadtext(text)
    @test loaded.solver isa RecoPlan{M4Extra.M4SolverC}
    @test loaded.solver.iterations == 6
    @test savedict(loaded)["plan"]["solver"]["_type"] == solverc
    @test M4Extra.M4SolverC in AIR.options(plan, "solver")
    # Only for this modality
    @test caught(() -> loadtext(replace(text, "\"M4Mod\"" => "\"named-modality\""), M4Named())) isa PlanError
  end

  @testset "Options" begin
    plan = m4_plan()
    solvers = AIR.options(plan, "solver")
    @test issetequal(solvers, [M4SolverA, M4SolverB, M4Types.Inner.M4SolverD, M4Extra.M4SolverC])
    @test AIR.options(plan, "pre") == [M4Pre]
    @test AIR.options(plan, [:pre]) == [M4Pre]
    @test isempty(AIR.options(plan, "scale"))
    @test isempty(AIR.options(plan, "pre.frames"))
    # Vectors of parameters and nested algorithms
    steps = toPlan(M4ParamAlgo(params = M4Steps(steps = AbstractM4Params[M4Pre()])))
    params = AIR.options(steps, "params")
    @test issetequal(params, [M4Pre, M4SolverA, M4SolverB, M4Types.Inner.M4SolverD, M4Extra.M4SolverC, M4Steps,
      M4Values, M4Custom, M4Tagged])
    two = toPlan(M4Two(first = m4_algo(), second = m4_algo()))
    @test M4Algo in AIR.options(two, "first")
    @test !(M4Pre in AIR.options(two, "first"))
    @test issetequal(AIR.options(two, "second.solver"), solvers)
    # Also from a subplan, the modality comes from the root algorithm
    @test isempty(AIR.options(plan.solver, "iterations"))
    # An invalid path
    @test caught(() -> AIR.options(plan, "nosuch")) isa PlanError
  end

  @testset "reconstruct by name" begin
    # Result: scale * numAverages * x
    @test reconstruct(M4Mod(), "direct", 1.0) == 2.0
    @test reconstruct(M4Mod(), "direct", 1.0; scale = 3.0) == 6.0
    @test reconstruct(M4Mod(), joinpath(M4_DIR, "direct.toml"), 1.0) == 2.0
    # Without cache, each call computes
    @test m4opcalls(() -> reconstruct(M4Mod(), "direct", 1.0; cache = false)) == 1
    @test m4opcalls(() -> reconstruct(M4Mod(), "direct", 1.0; cache = false)) == 1
  end

  @testset "reconstruct with kept plans" begin
    file = joinpath(M4_DIR, "kept.toml")
    savePlan(file, m4_plan(scale = 1.0), M4Mod())
    setmtime(file, time() - 100)
    AIR.emptycaches!(M4Mod())
    @test m4opcalls(() -> @test reconstruct(M4Mod(), "kept", 1.0) == 2.0) == 1
    # The plan store is reused
    @test m4opcalls(() -> @test reconstruct(M4Mod(), "kept", 1.0) == 2.0) == 0
    # Keywords apply to this call only
    @test m4opcalls(() -> @test reconstruct(M4Mod(), "kept", 1.0; scale = 5.0) == 10.0) == 0
    @test reconstruct(M4Mod(), "kept", 1.0) == 2.0
    @test m4opcalls(() -> @test reconstruct(M4Mod(), "kept", 1.0; numAverages = 3) == 3.0) == 1
    @test m4opcalls(() -> @test reconstruct(M4Mod(), "kept", 1.0) == 2.0) == 0
    @test m4opcalls(() -> reconstruct(M4Mod(), "kept", 1.0; numAverages = 3)) == 0
    # A call without cache does not use the kept plan
    @test m4opcalls(() -> reconstruct(M4Mod(), "kept", 1.0; cache = false)) == 1
    # Loading by path keeps the same plan as loading by name
    @test m4opcalls(() -> reconstruct(M4Mod(), file, 1.0)) == 0
    # A plan loaded by name is not changed by the kept plan's calls
    @test RecoPlan(M4Mod(), "kept").scale == 1.0
    # A changed file is loaded again
    savePlan(file, m4_plan(scale = 4.0), M4Mod())
    setmtime(file, time())
    @test m4opcalls(() -> @test reconstruct(M4Mod(), "kept", 1.0) == 8.0) == 1
    @test m4opcalls(() -> @test reconstruct(M4Mod(), "kept", 1.0) == 8.0) == 0
    # Emptying
    AIR.emptycaches!(M4Mod())
    @test m4opcalls(() -> @test reconstruct(M4Mod(), "kept", 1.0) == 8.0) == 1
    @test m4opcalls(() -> reconstruct(M4Mod(), "kept", 1.0)) == 0
    # Errors of keywords leave the kept plan unchanged
    @test caught(() -> reconstruct(M4Mod(), "kept", 1.0; scale = "high")) isa PlanErrors
    @test reconstruct(M4Mod(), "kept", 1.0) == 8.0
    # Several tasks share the kept plan
    results = fetch.([Threads.@spawn reconstruct(M4Mod(), "kept", Float64(i)) for i in 1:4])
    @test results == [8.0, 16.0, 24.0, 32.0]
    # The most recently used plans are kept, up to the size set for the modality
    other = joinpath(M4_DIR, "other.toml")
    savePlan(other, m4_plan(scale = 1.0), M4Mod())
    calls(name) = m4opcalls(() -> reconstruct(M4Mod(), name, 1.0))
    @test calls("other") == 1 && calls("kept") == 0 && calls("other") == 0
    @test cachesize!(M4Mod(), 1) == 1
    @test calls("other") == 0 && calls("kept") == 1 && calls("other") == 1
    # No plans are kept
    @test cachesize!(M4Mod(), 0) == 0
    @test calls("other") == 1 && calls("other") == 1
    @test_throws ArgumentError cachesize!(M4Mod(), -1)
    cachesize!(M4Mod(), 3)
    @test calls("other") == 1 && calls("other") == 0
    # The keyword `cache` is not the property of a plan
    solver = M4CacheSolver()
    @test reconstruct(M4Mod(), "kept", 1.0; solver) == 8.0
    @test_throws "has a property `cache`" reconstruct(M4Mod(), "kept", 1.0; solver, cache = false)
    @test_throws "has a property `cache`" reconstruct(M4Mod(), "kept", 1.0; solver, cache = true)
    form = joinpath(M4_DIR, "form.toml")
    saveForm(form, RecoForm(m4_plan(; scale = 1.0), [FormEntry(:scale)]), M4Mod())
    @test reconstruct(M4Mod(), "form", 1.0; solver, cache = false) == 2.0
    rm(form)
    AIR.emptycaches!(M4Mod())
    @test PlanRegistry().plans.maxsize == 3 && PlanRegistry(; maxplans = 5).plans.maxsize == 5
    rm(file)
    rm(other)
  end

  @testset "testplans" begin
    @test isnothing(caught(() -> AIR.testplans(M4Mod())))
    @test isnothing(caught(() -> AIR.testplans(M4BaseMod())))
  end
end
