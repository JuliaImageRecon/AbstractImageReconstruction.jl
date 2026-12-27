# A small modality with its own types
module FormTypes
using AbstractImageReconstruction
abstract type AbstractFormSolver <: AbstractImageReconstructionParameters end
@parameter struct FormCGNR <: AbstractFormSolver
  iterations::Int = 10
  @validate begin
    @assert iterations != 13 "iterations must not be 13"
  end
end
@parameter struct FormWeight <: AbstractImageReconstructionParameters
  value::Float64 = 1.0
end
@parameter struct FormNoWeight <: AbstractImageReconstructionParameters end
@parameter struct FormFISTA{W} <: AbstractFormSolver
  iterations::Int = 20
  step::Float64 = 0.5
  weight::W = FormNoWeight()
end
@parameter struct FormGrid <: AbstractImageReconstructionParameters
  shape::NTuple{2, Int}
  fov::Any = nothing
  spacing::Any = nothing
  origin::Any = nothing
  @validate begin
    @assert isnothing(fov) || isnothing(spacing) "give either fov or spacing"
    @assert isnothing(origin) "no origin"
  end
end
@reconstruction struct FormAlgo{S <: AbstractFormSolver} <: AbstractImageReconstructionAlgorithm
  grid::FormGrid
  solver::S
  window::Symbol = :hann
  first::Float64 = 1.0
  second::Float64 = 1.0
end
AbstractImageReconstruction.perform(algo::FormAlgo, x) = x * algo.first * algo.solver.iterations
end
using .FormTypes: FormCGNR, FormFISTA, FormWeight, FormNoWeight, FormGrid, FormAlgo

struct FormMod <: AbstractModality end
const FORM_DIR = mktempdir()
const FORM_REGISTRY = AIR.PlanRegistry(paths = [FORM_DIR], modules = [FormTypes])
AIR.registry(::FormMod) = FORM_REGISTRY
AIR.modality(::Type{<:FormAlgo}) = FormMod()

const FORM_FILE = """
modality = "FormMod"
syntax = 1

[plan]
_type = "FormTypes.FormAlgo"
    [plan.grid]
    _type = "FormTypes.FormGrid"
    shape = [8, 8]
    [plan.solver]
    _type = "FormTypes.FormCGNR"
    iterations = 5

[form.display]
title = "Test"

[[form.entries]]
key = "solver"
label = "Solver"
target = "solver"
    [[form.entries.choices]]
    name = "CGNR"
    [[form.entries.choices]]
    name = "FISTA"
        [form.entries.choices.value]
        _type = "FormTypes.FormFISTA"
        iterations = 30
            [form.entries.choices.value.weight]
            _type = "FormTypes.FormNoWeight"

[[form.entries]]
key = "iterations"
aliases = ["iters"]
label = "Iterations"
help = "More iterations take longer."
target = "solver.iterations"
limits = [1, 50]
display = { widget = "slider", marks = [1, 25, 50] }

[[form.entries]]
key = "regularization"
label = "Regularization"
target = "solver.weight"
    [[form.entries.choices]]
    name = "None"
    [[form.entries.choices]]
    name = "Weighted"
    value = { _type = "FormTypes.FormWeight" }

[[form.entries]]
key = "weight"
label = "Weight"
target = "solver.weight.value"

[[form.entries]]
key = "smoothing"
label = "Smoothing"
target = "window"
choices = [{ name = "Hann", value = "hann" }, { name = "None", value = "ramp" }]

[[form.entries]]
key = "scale"
label = "Scale"
target = ["first", "second"]

[[form.entries]]
key = "size"
label = "Size"
target = "grid.fov"

[[form.entries]]
key = "voxel"
label = "Voxel size"
target = "grid.spacing"
"""
write(joinpath(FORM_DIR, "form.toml"), FORM_FILE)
testform(text = FORM_FILE) = loadForm(IOBuffer(text), FormMod())
formtext(form) = sprint(io -> saveForm(io, form, FormMod()))
findkey(form, key) = AIR.findentry(form, key)

@testset "RecoForms" begin
  @testset "Values" begin
    form = RecoForm(FormMod(), "form")
    @test form.display["title"] == "Test"
    @test form[:iterations] == 5 == form[:iters]
    form[:iterations] = 6
    @test form.plan.solver.iterations == 6
    # Both targets
    form[:scale] = 2
    @test form.plan.first == form.plan.second == 2.0
    @test ismissing(form[:size])
    # Errors name the key and change nothing
    for (key, value) in ((:iterations, 51), (:iterations, 2.5), (:scale, "x"))
      before = form[key]
      err = caught(() -> form[key] = value)
      @test err isa PlanError && err.path == string(key)
      @test isequal(form[key], before)
    end
    err = caught(() -> form[:iteration] = 2)
    @test err isa PlanError && first(err.names) == "iterations"
    entry = findkey(form, :iterations)
    @test entry.display == Dict("widget" => "slider", "marks" => [1, 25, 50])
    @test entry.help == "More iterations take longer."
  end

  @testset "Choices" begin
    form = testform()
    current(key) = AIR.choice(form, findkey(form, key))
    active(key) = AIR.isactive(form, findkey(form, key))
    # Plain values, by name or as a value; another value is no choice
    @test isnothing(current(:smoothing))
    form[:smoothing] = "None"
    @test form.plan.window == :ramp && current(:smoothing) == "None"
    form[:smoothing] = :hann
    @test current(:smoothing) == "Hann"
    form[:smoothing] = :cosine
    @test isnothing(current(:smoothing))
    # Plans keep their values while another one is chosen
    @test current(:solver) == "CGNR" && !active(:regularization)
    form[:iterations] = 7
    form[:solver] = "FISTA"
    @test form.plan.solver isa RecoPlan{FormFISTA} && form[:iterations] == 30
    form[:iterations] = 31
    form[:solver] = "CGNR"
    @test form[:iterations] == 7
    form[:solver] = "FISTA"
    @test form[:iterations] == 31
    # Choices within a choice
    @test current(:regularization) == "None" && !active(:weight)
    form[:regularization] = "Weighted"
    @test active(:weight)
    form[:weight] = 3
    @test build(form).solver.weight.value == 3.0
    form[:solver] = "CGNR"
    @test !active(:weight) && ismissing(form[:weight])
    err = caught(() -> form[:weight] = 1)
    @test err isa PlanError && err.path == "weight"
    # A plan that is no choice
    form.plan.solver = FormFISTA(iterations = 2)
    @test isnothing(current(:solver)) && form[:iterations] == 2
  end

  @testset "Setting many" begin
    form = testform()
    # In any order, values within choices that the call makes
    setAll!(form; weight = 4, iters = 9, regularization = "Weighted", solver = "FISTA")
    @test form.plan.solver.weight.value == 4.0 && form.plan.solver.iterations == 9
    before = formtext(form)
    err = caught(() -> setAll!(form; iterations = 100, solver = "CGNR", scale = "x", unknown = 1, smoothing = "None"))
    @test err isa PlanErrors
    @test issetequal([e.path for e in err.errors], ["iterations", "scale", "unknown"])
    @test formtext(form) == before
    @test caught(() -> setAll!(form; iterations = 3, iters = 4)) isa PlanErrors
    # A dictionary, and a plan as value
    plan = RecoPlan(FormCGNR; iterations = 3)
    setAll!(form, Dict("solver" => plan))
    @test form.plan.solver === plan
  end

  @testset "Building" begin
    form = testform()
    @test build(form) isa FormAlgo
    setAll!(form; size = (1, 1), voxel = (1, 1), iterations = 13)
    form.plan.grid.origin = 1
    err = caught(() -> build(form))
    @test err isa PlanErrors
    paths = [e.path => e.names for e in err.errors]
    @test ("" => ["size", "voxel"]) in paths
    @test ("iterations" => String[]) in paths
    # A property that the form does not have
    @test ("" => ["grid.origin"]) in paths
  end

  @testset "Copies" begin
    form = testform()
    other = copy(form)
    setAll!(other; solver = "FISTA", regularization = "Weighted", weight = 2)
    @test form.plan.solver isa RecoPlan{FormCGNR}
    form[:solver] = "FISTA"
    @test AIR.choice(form, findkey(form, :regularization)) == "None"
    again = copy(other)
    @test AIR.choice(again, findkey(again, :regularization)) == "Weighted" && again[:weight] == 2.0
  end

  @testset "Files" begin
    form = testform()
    setAll!(form; solver = "FISTA", regularization = "Weighted", weight = 2, smoothing = "None")
    text = formtext(form)
    again = loadForm(IOBuffer(text), FormMod())
    @test TOML.parse(formtext(again)) == TOML.parse(text)
    @test again[:weight] == 2.0
    again[:solver] = "CGNR"
    @test again[:iterations] == 5
    again[:solver] = "FISTA"
    @test again[:weight] == 2.0
    # The plan of a form file
    @test loadPlan(IOBuffer(text), FormMod()).solver.weight.value == 2.0
    @test RecoPlan(FormMod(), "form"; iterations = 4).solver.iterations == 4
    @test testplans(FormMod())
    file = joinpath(mktempdir(), "saved.toml")
    saveForm(file, form)
    @test RecoForm(FormMod(), file; weight = 5)[:weight] == 5.0

    broken(old, new) = caught(() -> testform(replace(FORM_FILE, old => new)))
    err = broken("aliases = [\"iters\"]", "alias = [\"iters\"]")
    @test err isa PlanError && err.path == "form.entries[2].alias"
    @test broken("label = \"Iterations\"\n", "") isa PlanError
    @test broken("target = \"solver.iterations\"", "target = \"solver.iteration\"") isa PlanError
    @test broken("aliases = [\"iters\"]", "aliases = [\"solver\"]") isa PlanError
    @test broken("limits = [1, 50]", "limits = [50, 1]") isa PlanError
    @test broken("limits = [1, 50]", "limits = 50") isa PlanError
    @test broken("FormTypes.FormWeight", "FormTypes.Nothing") isa PlanError
    @test caught(() -> testform(first(split(FORM_FILE, "[form.display]")))) isa PlanError
  end

  @testset "Reconstructing by name" begin
    for cache in (false, true, true)
      @test reconstruct(FormMod(), "form", 1.0; cache) == 5.0
      @test reconstruct(FormMod(), "form", 1.0; cache, solver = "FISTA", iterations = 2, scale = 2) == 4.0
    end
    # Only the keys of the form
    @test caught(() -> reconstruct(FormMod(), "form", 1.0; window = :ramp)) isa PlanErrors
  end

  @testset "Constructing" begin
    plan = testform().plan
    @test_throws PlanError RecoForm(plan, [FormEntry(:a, "solver.a"; label = "A")])
    @test_throws ArgumentError RecoForm(plan, [FormEntry(:first; label = "A"), FormEntry(:b, "second"; label = "B",
                                                                                         aliases = [:first])])
    @test_throws UndefKeywordError FormEntry(:first)
    @test_throws ArgumentError FormEntry(:a, ["first", "second"]; label = "A", choices = ["x" => FormCGNR()])
    form = RecoForm(plan, [FormEntry(:solver; label = "Solver", choices = ["Slow" => FormCGNR(iterations = 40)])])
    form[:solver] = "Slow"
    @test build(form).solver.iterations == 40
    text = sprint(show, MIME"text/plain"(), testform())
    @test occursin("iterations = 5", text) && occursin("\"CGNR\"", text) && !occursin("weight =", text)
  end
end
