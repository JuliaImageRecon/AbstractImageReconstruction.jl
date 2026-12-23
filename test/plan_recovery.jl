# Recovering plans saved with an older version of a modality package: version 1 of the package `RecPkg` saves, version
# 2 loads with `recovertype` and `recoverproperty`

# Version 1
module RecV1
module RecPkg
using AbstractImageReconstruction
using StructUtils

abstract type AbstractRecAlgo <: AbstractImageReconstructionAlgorithm end
abstract type AbstractRecParams <: AbstractImageReconstructionParameters end

rec_double(x) = 2x
rec_flag(x) = x ? 1.0 : 0.0

# Version 2 renames `nframes` to `frames` and drops `verbose`
@parameter struct RecPre <: AbstractRecParams
  nframes::Vector{Int64} = Int64[]
  numAverages::Int64 = 1
  verbose::Bool = false
end

# Removed in version 2: recovered as `RecSolver` with the properties `iterations` and `reg`
@parameter struct RecOldSolver <: AbstractRecParams
  maxiter::Int64 = 10
  lambda::Float64 = 0.1
  scale::Float64 = 1.0
  offset::Float64 = 0.0
  sub::Union{Nothing, AbstractRecParams} = nothing
end

@parameter struct RecSteps <: AbstractRecParams
  steps::Vector{AbstractRecParams} = AbstractRecParams[]
  unit::Any = nothing
end

# Removed in version 2: a value recovered as a `RecUnit`
struct RecOldUnit
  x::Float64
end

@reconstruction struct RecAlgo{P <: AbstractRecParams, S <: AbstractRecParams} <: AbstractRecAlgo
  pre::P
  solver::S
end
AbstractImageReconstruction.perform(algo::RecAlgo, x) = x
end # module RecPkg
end # module RecV1

# Version 2
module RecV2
module RecPkg
using AbstractImageReconstruction

abstract type AbstractRecAlgo <: AbstractImageReconstructionAlgorithm end
abstract type AbstractRecParams <: AbstractImageReconstructionParameters end

rec_double(x) = 2x
rec_flag(x) = x ? 1.0 : 0.0

@parameter struct RecPre <: AbstractRecParams
  frames::Vector{Int64} = Int64[]
  numAverages::Int64 = 1
end

@parameter struct RecSolver <: AbstractRecParams
  iterations::Int64 = 10
  reg::Float64 = 0.1
  scale::Float64 = 1.0
  offset::Float64 = 0.0
  sub::Union{Nothing, AbstractRecParams} = nothing
end

@parameter struct RecSteps <: AbstractRecParams
  steps::Vector{AbstractRecParams} = AbstractRecParams[]
  unit::Any = nothing
end

struct RecUnit
  x::Float64
end

@reconstruction struct RecAlgo{P <: AbstractRecParams, S <: AbstractRecParams} <: AbstractRecAlgo
  pre::P
  solver::S
end
AbstractImageReconstruction.perform(algo::RecAlgo, x) = x
end # module RecPkg
end # module RecV2

# The modality of each version, with the same name in files
struct RecMod1 <: AbstractModality end
const REC_REGISTRY1 = AIR.PlanRegistry(paths = String[], modules = [RecV1.RecPkg])
AIR.registry(::RecMod1) = REC_REGISTRY1
AIR.modalityname(::RecMod1) = "RecMod"
StructUtils.lower(::RecMod1, x::RecV1.RecPkg.RecOldUnit) = StructUtils.make(Dict{String, Any}, x)

struct RecMod2 <: AbstractModality end
const REC_REGISTRY2 = AIR.PlanRegistry(paths = String[], modules = [RecV2.RecPkg])
AIR.registry(::RecMod2) = REC_REGISTRY2
AIR.modalityname(::RecMod2) = "RecMod"
StructUtils.lower(::RecMod2, x::RecV2.RecPkg.RecUnit) = StructUtils.make(Dict{String, Any}, x)
StructUtils.lift(::RecMod2, ::Type{T}, source::AbstractDict) where {T <: RecV2.RecPkg.RecUnit} =
  StructUtils.make(RecMod2(), T, source)

# A version of its own, defined for the supertype
abstract type AbstractRecVersioned <: AbstractModality end
struct RecVersioned <: AbstractRecVersioned end
AIR.registry(::RecVersioned) = REC_REGISTRY2
AIR.planversion(::AbstractRecVersioned) = v"0.2"

# Version 2 without hooks
struct RecStrict <: AbstractModality end
AIR.registry(::RecStrict) = REC_REGISTRY2
AIR.modalityname(::RecStrict) = "RecMod"
StructUtils.lift(::RecStrict, ::Type{T}, source::AbstractDict) where {T <: RecV2.RecPkg.RecUnit} =
  StructUtils.make(RecStrict(), T, source)

# The calls of the hooks: (hook, name, data, version)
const REC_CALLS = Any[]

function AIR.recovertype(::RecMod2, name::String, properties::Dict{String, Any}, version)
  push!(REC_CALLS, (:type, name, deepcopy(properties), version))
  if endswith(name, "RecPkg.RecOldSolver")
    # A new table with copies of the data: nested plans keep their types as `SavedPlan`s
    renames = Dict("maxiter" => "iterations", "lambda" => "reg")
    return RecV2.RecPkg.RecSolver => Dict{String, Any}(get(renames, k, k) => deepcopy(v) for (k, v) in properties)
  elseif endswith(name, "RecPkg.RecOldUnit")
    return RecV2.RecPkg.RecUnit(properties["x"])
  elseif endswith(name, "RecPkg.RecBogus")
    # Recovered into a type that lacks one of the properties
    return RecV2.RecPkg.RecPre => Dict{String, Any}("frames" => [1], "nosuchproperty" => 1)
  end
  return nothing
end

function AIR.recoverproperty(::RecMod2, T::Type, name::String, data, version)
  push!(REC_CALLS, (:property, name, deepcopy(data), version))
  if T <: RecV2.RecPkg.RecPre
    name == "nframes" && return "frames" => data
    name == "verbose" && return missing
  end
  return nothing
end

# Whether `x` holds a key that starts with `_` at any depth
hasairkey(x) = x isa AbstractDict ? any(k -> startswith(k, "_") || hasairkey(x[k]), keys(x)) :
               x isa AbstractVector ? any(hasairkey, x) : false

# A plan of version 1: a removed solver type with links and a nested removed solver, renamed and dropped properties,
# and a removed value type in a vector of parameters
function recv1plan()
  P = RecV1.RecPkg
  sub = RecoPlan(P.RecOldSolver; maxiter = 3, lambda = 0.5)
  solver = RecoPlan(P.RecOldSolver; maxiter = 20, lambda = 0.01, sub = sub)
  plan = RecoPlan(P.RecAlgo; pre = RecoPlan(P.RecPre; nframes = [1, 2, 3], numAverages = 4, verbose = true),
    solver = solver)
  link!(P.rec_double, plan.solver, :scale, plan.pre, :numAverages)
  link!(P.rec_flag, plan.solver, :offset, plan.pre, :verbose)
  return plan
end

# The text of a file of version 1, with the version of the package in the header (test modules have none)
function recv1text(plan = recv1plan(); version = "1.0.0")
  d = savedict(plan, RecMod1())
  isnothing(version) || (d["version"] = version)
  return tomltext(d)
end

# The loaded plan and the warnings of loading
function recload(text, style = RecMod2())
  empty!(REC_CALLS)
  logs, plan = Test.collect_test_logs(() -> loadtext(text, style))
  return plan, filter(l -> l.level == Base.CoreLogging.Warn, logs)
end

@testset "Recovering plans of older package versions" begin
  @testset "Header" begin
    d = savedict(recv1plan(), RecMod1())
    @test d["modality"] == "RecMod"
    @test d["syntax"] == 1
    # The test modules have no package version
    @test !haskey(d, "version")
    @test !haskey(d, "format")
    # A modality with a version of its own
    @test savedict(RecoPlan(RecV2.RecPkg.RecPre), RecVersioned())["version"] == "0.2.0"
    # A file with a newer syntax
    d["syntax"] = 99
    err = caught(() -> loadtext(tomltext(d), RecMod1()))
    @test err isa PlanError
    @test occursin("syntax", errtext(err))
  end

  @testset "Plans of the same version need no hooks" begin
    P = RecV2.RecPkg
    plan = RecoPlan(P.RecAlgo; pre = RecoPlan(P.RecPre; frames = [1]), solver = RecoPlan(P.RecSolver; iterations = 2))
    loaded, warnings = recload(savetext(plan, RecMod2()))
    @test isempty(REC_CALLS)
    @test isempty(warnings)
    @test savetext(loaded, RecMod2()) == savetext(plan, RecMod2())
  end

  @testset "Removed type, renamed and dropped properties" begin
    loaded, warnings = recload(recv1text())
    P = RecV2.RecPkg
    @test loaded isa RecoPlan{P.RecAlgo}
    # Renamed and dropped properties of a type that still exists
    @test loaded.pre isa RecoPlan{P.RecPre}
    @test loaded.pre.frames == [1, 2, 3]
    @test loaded.pre.numAverages == 4
    # The removed type, recovered with renamed properties
    @test loaded.solver isa RecoPlan{P.RecSolver}
    @test loaded.solver.iterations == 20
    @test loaded.solver.reg == 0.01
    # Nested: the removed type in a property of the recovered node
    @test loaded.solver.sub isa RecoPlan{P.RecSolver}
    @test loaded.solver.sub.iterations == 3
    @test loaded.solver.sub.reg == 0.5
    @test AbstractTrees.parent(loaded.solver.sub) === loaded.solver
    # The hooks get the names, the properties as plain data without keys of AIR, and the version
    types = filter(c -> c[1] === :type, REC_CALLS)
    @test count(c -> endswith(c[2], "RecPkg.RecOldSolver"), types) == 2
    @test all(c -> c[4] == v"1.0.0", REC_CALLS)
    @test all(c -> c[4] isa VersionNumber, REC_CALLS)
    outer = only(filter(c -> haskey(c[3], "sub"), types))
    @test outer[3]["maxiter"] == 20
    @test outer[3]["lambda"] == 0.01
    @test !hasairkey(outer[3])
    props = filter(c -> c[1] === :property, REC_CALLS)
    @test issetequal([(c[2], c[3]) for c in props], [("nframes", [1, 2, 3]), ("verbose", true)])
    # The built algorithm is of version 2
    algo = build(loaded)
    @test algo isa P.RecAlgo
    @test algo.solver.sub isa P.RecSolver
    # Saved again, the plan is a plan of version 2
    resaved = savetext(loaded, RecMod2())
    @test !occursin("RecOldSolver", resaved)
    @test !occursin("nframes", resaved)
    @test !occursin("verbose", resaved)
    @test isempty(last(recload(resaved)))
    @test isempty(REC_CALLS)
  end

  @testset "A hook that rebuilds nested data keeps the nested types" begin
    P1 = RecV1.RecPkg
    solver = RecoPlan(P1.RecOldSolver; maxiter = 2, sub = RecoPlan(P1.RecPre; numAverages = 3))
    loaded, warnings = recload(recv1text(RecoPlan(P1.RecAlgo; solver)))
    call = only(filter(c -> c[1] === :type, REC_CALLS))
    sub = call[3]["sub"]
    @test sub isa AIR.SavedPlan
    @test endswith(sub.type, "RecPkg.RecPre")
    @test sub.properties == Dict("numAverages" => 3)
    @test loaded.solver isa RecoPlan{RecV2.RecPkg.RecSolver}
    @test loaded.solver.sub isa RecoPlan{RecV2.RecPkg.RecPre}
    @test loaded.solver.sub.numAverages == 3
  end

  @testset "Links of recovered nodes" begin
    loaded, warnings = recload(recv1text())
    # The source of `scale` resolves: the link is kept
    @test isderived(loaded.solver, :scale)
    @test loaded.solver.scale == 8.0
    loaded.pre.numAverages = 5
    @test loaded.solver.scale == 10.0
    # The source of `offset` (`pre.verbose`) is dropped: the link is dropped
    @test isnothing(AIR.planproperty(loaded.solver, :offset).link)
    @test ismissing(loaded.solver, :offset)
  end

  @testset "One warning with the paths" begin
    _, warnings = recload(recv1text())
    @test length(warnings) == 1
    message = string(only(warnings).message)
    for path in ("pre.nframes", "pre.verbose", "solver", "solver.sub", "solver.offset")
      @test occursin(path, message)
    end
    @test occursin("RecOldSolver", message)
  end

  @testset "Without a version in the header the hooks get nothing" begin
    loaded, _ = recload(recv1text(; version = nothing))
    @test loaded.solver isa RecoPlan{RecV2.RecPkg.RecSolver}
    @test !isempty(REC_CALLS)
    @test all(c -> isnothing(c[4]), REC_CALLS)
  end

  @testset "Nested in a vector, and a tagged value returned ready" begin
    P1 = RecV1.RecPkg
    steps = RecoPlan(P1.RecSteps; steps = [RecoPlan(P1.RecPre; nframes = [7]),
      RecoPlan(P1.RecOldSolver; maxiter = 5)], unit = P1.RecOldUnit(2.5))
    plan = RecoPlan(P1.RecAlgo; pre = RecoPlan(P1.RecPre; verbose = false), solver = steps)
    text = recv1text(plan)
    @test occursin("RecOldUnit", text)
    loaded, warnings = recload(text)
    P = RecV2.RecPkg
    @test getpath(loaded, "solver.steps[1]") isa RecoPlan{P.RecPre}
    @test getpath(loaded, "solver.steps[1].frames") == [7]
    @test getpath(loaded, "solver.steps[2]") isa RecoPlan{P.RecSolver}
    @test getpath(loaded, "solver.steps[2].iterations") == 5
    # The tagged value: the hook gets its plain data and returns the value
    @test loaded.solver.unit === P.RecUnit(2.5)
    unitcall = only(filter(c -> c[1] === :type && endswith(c[2], "RecOldUnit"), REC_CALLS))
    @test unitcall[3] == Dict("x" => 2.5)
    @test length(warnings) == 1
    message = string(only(warnings).message)
    for path in ("solver.steps[1].nframes", "solver.steps[2]", "solver.unit", "pre.verbose")
      @test occursin(path, message)
    end
    @test build(loaded).solver.unit === P.RecUnit(2.5)
  end

  @testset "Defaults stay strict" begin
    text = recv1text()
    # Without hooks: the removed type and the unknown properties are errors
    err = caught(() -> loadtext(text, RecStrict()))
    @test err isa PlanError
    @test pathis(err, "solver") || pathis(err, "solver._type") || pathis(err, "pre.nframes") ||
          pathis(err, "pre.verbose")
    P1 = RecV1.RecPkg
    onlypre = recv1text(RecoPlan(P1.RecAlgo; pre = RecoPlan(P1.RecPre; nframes = [1])))
    err = caught(() -> loadtext(onlypre, RecStrict()))
    @test err isa PlanError
    @test pathis(err, "pre.nframes")
    onlytype = recv1text(RecoPlan(P1.RecAlgo; solver = RecoPlan(P1.RecOldSolver; maxiter = 1)))
    err = caught(() -> loadtext(onlytype, RecStrict()))
    @test err isa PlanError
    @test pathis(err, "solver") || pathis(err, "solver._type")
    @test occursin("RecOldSolver", errtext(err))
    # Hooks that return `nothing`: an unknown type and an unknown property
    d = savedict(recv1plan(), RecMod1())
    d["plan"]["solver"]["_type"] = replace(d["plan"]["solver"]["_type"], "RecOldSolver" => "RecGone")
    err = caught(() -> recload(tomltext(d)))
    @test err isa PlanError
    @test pathis(err, "solver") || pathis(err, "solver._type")
    d = savedict(recv1plan(), RecMod1())
    d["plan"]["pre"]["other"] = 1
    err = caught(() -> recload(tomltext(d)))
    @test err isa PlanError
    @test pathis(err, "pre.other")
    # Loading continues strictly with the recovered type
    d = savedict(recv1plan(), RecMod1())
    d["plan"]["pre"]["_type"] = replace(d["plan"]["pre"]["_type"], "RecPre" => "RecBogus")
    err = caught(() -> recload(tomltext(d)))
    @test err isa PlanError
    @test pathis(err, "pre.nosuchproperty")
    # A value of the recovered properties of the wrong type
    d = savedict(recv1plan(), RecMod1())
    d["plan"]["solver"]["maxiter"] = "many"
    err = caught(() -> recload(tomltext(d)))
    @test err isa PlanError
    @test pathis(err, "solver.iterations") || pathis(err, "solver.maxiter")
    # The default hooks return nothing
    @test isnothing(AIR.recovertype(RecStrict(), "RecPkg.RecOldSolver", Dict{String, Any}(), nothing))
    @test isnothing(AIR.recoverproperty(RecStrict(), RecV2.RecPkg.RecPre, "nframes", [1], nothing))
  end
end
