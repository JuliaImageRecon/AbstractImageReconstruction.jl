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
  "Size of a step."
  step::Float64 = 0.5
  weight::W = FormNoWeight()
end
@parameter struct FormWrapped{S <: AbstractFormSolver} <: AbstractFormSolver
  inner::S
end
@parameter struct FormWeights{W <: Vector{<:FormWeight}} <: AbstractImageReconstructionParameters
  weights::W = FormWeight[]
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
using .FormTypes: FormCGNR, FormFISTA, FormWrapped, FormWeight, FormWeights, FormNoWeight, FormGrid, FormAlgo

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

[form]
label = "Test"
help = "A form for the tests."

[form.custom.viewer]
title = "Test"
iterations = { widget = "slider", marks = [1, 25, 50] }

[[form.entries]]
key = "solver"
label = "Solver"
target = "solver"
group = "Solver"
    [[form.entries.choices]]
    name = "CGNR"
        [[form.entries.choices.entries]]
        key = "iterations"
        aliases = ["iters"]
        label = "Iterations"
        help = "More iterations take longer."
        target = "iterations"
        limits = [1, 50]
    [[form.entries.choices]]
    name = "FISTA"
    help = "Needs a step."
        [form.entries.choices.value]
        _type = "FormTypes.FormFISTA"
        iterations = 30
            [form.entries.choices.value.weight]
            _type = "FormTypes.FormNoWeight"
        [[form.entries.choices.entries]]
        key = "iterations"
        aliases = ["iters"]
        label = "Iterations"
        target = "iterations"
        limits = [2, 40]
        [[form.entries.choices.entries]]
        key = "step"
        target = "step"
        [[form.entries.choices.entries]]
        key = "regularization"
        label = "Regularization"
        target = "weight"
            [[form.entries.choices.entries.choices]]
            name = "None"
            [[form.entries.choices.entries.choices]]
            name = "Weighted"
            value = { _type = "FormTypes.FormWeight" }
                [[form.entries.choices.entries.choices.entries]]
                key = "weight"
                label = "Weight"
                target = "value"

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
unit = "mm"
target = "grid.spacing"

[[form.entries]]
key = "shape"
target = "grid.shape"
"""
write(joinpath(FORM_DIR, "form.toml"), FORM_FILE)
testform(text = FORM_FILE) = loadForm(IOBuffer(text), FormMod())
formtext(form) = sprint(io -> saveForm(io, form, FormMod()))
entryof(form, key) = AIR.findentry(form, key)

@testset "RecoForms" begin
  @testset "Values" begin
    form = RecoForm(FormMod(), "form")
    @test AIR.label(form) == "Test" && AIR.helptext(form) == "A form for the tests."
    @test AIR.custom(form)["viewer"]["iterations"] == Dict("widget" => "slider", "marks" => [1, 25, 50])
    @test form[:iterations] == 5 == form[:iters] == form.iterations
    form[:iterations] = 6
    @test RecoPlan(form).solver.iterations == 6
    form.iterations = 7
    @test RecoPlan(form).solver.iterations == 7
    # The properties are the active settings, so the names of the fields can be keys
    @test propertynames(form) == keys(form) && :iterations in keys(form) && !(:weight in keys(form))
    @test_throws PlanError form.plan
    @test RecoForm(RecoPlan(testform()), [FormEntry(:label, "solver.iterations")]).label == RecoPlan(testform()).solver.iterations
    # Both targets
    form[:scale] = 2
    @test RecoPlan(form).first == RecoPlan(form).second == 2.0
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
    entry = entryof(form, :iterations)
    @test entry.help == "More iterations take longer." && entryof(form, :solver).group == "Solver"
    @test entryof(form, :voxel).unit == "mm" && entryof(form, :shape).label == "shape"
    # In words without types
    cause(key, value) = caught(() -> form[key] = value).cause
    @test cause(:iterations, "abc") == "Iterations must be a whole number, got \"abc\""
    @test cause(:iterations, 51) == "Iterations must lie between 1 and 50, got 51"
    @test cause(:scale, "x") == "Scale must be a number, got \"x\""
    @test cause(:shape, (1, 2, 3)) == "shape must be 2 whole numbers, got (1, 2, 3)"
    @test cause(:smoothing, 1) == "Smoothing must be one of \"Hann\", \"None\", got 1"
    @test cause(:weight, 1) == "Weight exists only with solver = \"FISTA\" and regularization = \"Weighted\""
  end

  @testset "Choices" begin
    form = testform()
    current(key) = AIR.choice(form, key)
    active(key) = haskey(form, key)
    # Plain values, by name or as a value; another value is no choice
    @test isnothing(current(:smoothing))
    form[:smoothing] = "None"
    @test RecoPlan(form).window == :ramp && current(:smoothing) == "None"
    form[:smoothing] = :hann
    @test current(:smoothing) == "Hann"
    form[:smoothing] = :cosine
    @test isnothing(current(:smoothing))
    # The entries of the chosen form are active, with their texts and limits
    @test current(:solver) == "CGNR" && !active(:regularization) && !active(:step)
    @test keys(form)[1:3] == [:solver, :iterations, :smoothing]
    @test eltype(collect(form)) == FormEntry && [e.key for e in form] == keys(form) && length(form) == length(keys(form))
    @test haskey(form, :iters) && Dict(pairs(form))[:iterations] == 5
    form[:solver] = "FISTA"
    @test RecoPlan(form).solver isa RecoPlan{FormFISTA} && active(:step)
    @test entryof(form, :iterations).limits == (2, 40)
    @test caught(() -> form[:iterations] = 45).cause == "Iterations must lie between 2 and 40, got 45"
    # The same key is the same setting: a value that was set is kept
    @test form[:iterations] == 5
    form[:iterations] = 31
    form[:solver] = "CGNR"
    @test form[:iterations] == 31
    # unless the new entry does not take it
    form[:iterations] = 1
    form[:solver] = "FISTA"
    @test form[:iterations] == 31
    # or it was not set
    RecoPlan(form).solver.iterations = missing
    form[:solver] = "CGNR"
    @test form[:iterations] == 1
    # or the label is another one, so it is another setting
    named(label) = [FormEntry(:n, "iterations"; label)]
    plan = RecoPlan(testform())
    renamed = RecoForm(plan, [FormEntry(:solver; choices = ["A" => RecoForm(plan.solver, named("Steps")),
      "B" => RecoForm(RecoPlan(FormCGNR; iterations = 3), named("Sweeps")),
      "C" => RecoForm(RecoPlan(FormCGNR; iterations = 4), named("Sweeps"))])])
    renamed.solver = "B"
    @test renamed.n == 3
    renamed.solver = "C"
    @test renamed.n == 3
    # Values with a key of their own are there when chosen again
    form[:solver] = "FISTA"
    form[:step] = 0.1
    form[:solver] = "CGNR"
    @test ismissing(form[:step])
    form[:solver] = "FISTA"
    @test form[:step] == 0.1
    # The docstring of the field is the help of an entry without one, and not saved
    @test entryof(form, :step).help == "Size of a step." && !occursin("Size of a step.", formtext(form))
    @test isnothing(entryof(form, :regularization).help)
    # and printed in place of a missing label
    @test occursin("step = 0.1  # Size of a step\n", repr("text/plain", form))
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
    # A plan that is no choice has no settings
    RecoPlan(form).solver = FormFISTA(iterations = 2)
    @test isnothing(current(:solver)) && !active(:iterations) && ismissing(form[:iterations])
  end

  @testset "Setting many" begin
    form = testform()
    # In any order, values within choices that the call makes
    setAll!(form; weight = 4, iters = 9, regularization = "Weighted", solver = "FISTA")
    @test RecoPlan(form).solver.weight.value == 4.0 && RecoPlan(form).solver.iterations == 9
    before = formtext(form)
    err = caught(() -> setAll!(form; iterations = 100, solver = "CGNR", scale = "x", unknown = 1, smoothing = "None"))
    @test err isa PlanErrors
    @test issetequal([e.path for e in err.errors], ["iterations", "scale", "unknown"])
    @test formtext(form) == before
    @test caught(() -> setAll!(form; iterations = 3, iters = 4)) isa PlanErrors
    # The new choice decides which entry a key belongs to
    setAll!(form; iterations = 40, solver = "FISTA")
    @test RecoPlan(form).solver.iterations == 40
    @test only(caught(() -> setAll!(form; iterations = 45, solver = "FISTA")).errors).cause ==
          "Iterations must lie between 2 and 40, got 45"
    # A dictionary, and a plan as value
    plan = RecoPlan(FormCGNR; iterations = 3)
    setAll!(form, Dict("solver" => plan))
    @test RecoPlan(form).solver === plan
  end

  @testset "Building" begin
    form = testform()
    @test build(form) isa FormAlgo
    setAll!(form; size = (1, 1), voxel = (1, 1), iterations = 13)
    RecoPlan(form).grid.origin = 1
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
    @test RecoPlan(form).solver isa RecoPlan{FormCGNR}
    form[:solver] = "FISTA"
    @test AIR.choice(form, :regularization) == "None"
    again = copy(other)
    @test AIR.choice(again, :regularization) == "Weighted" && again[:weight] == 2.0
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
    @test AIR.helptext(last(entryof(again, :solver).choices[2])) == "Needs a step."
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
    @test err isa PlanError && err.path == "form.entries[1].choices[1].entries[1].alias"
    @test broken("key = \"iterations\"\n", "") isa PlanError
    @test broken("target = \"iterations\"", "target = \"iteration\"") isa PlanError
    @test broken("aliases = [\"iters\"]", "aliases = [\"solver\"]") isa PlanError
    @test broken("limits = [1, 50]", "limits = [50, 1]") isa PlanError
    @test broken("limits = [1, 50]", "limits = 50") isa PlanError
    @test broken("FormTypes.FormWeight", "FormTypes.Nothing") isa PlanError
    # A choice with a plain value has no entries
    @test broken("value = \"hann\"", "value = \"hann\", help = \"text\"").path == "form.entries[2].choices[1].help"
    @test broken("name = \"Hann\"", "name = 1.5") isa PlanError
    @test caught(() -> testform(first(split(FORM_FILE, "[form]")))) isa PlanError
  end

  @testset "Reconstructing by name" begin
    for cache in (false, true, true)
      @test reconstruct(FormMod(), "form", 1.0; cache) == 5.0
      @test reconstruct(FormMod(), "form", 1.0; cache, solver = "FISTA", iterations = 2, scale = 2) == 4.0
    end
    reco(; kwargs...) = reconstruct(FormMod(), "form", 1.0; kwargs...)
    # Other names are properties of the plan, in any order with the choices
    @test reco(; first = 3, step = 0.1, iterations = 2, solver = "FISTA") == 6.0
    # The key of the form goes before a property of the same name
    @test reco(; iters = 2, scale = 3, second = 1) == 6.0
    @test (@test_logs (:warn, r"`iteration` is skipped.*did you mean `iterations`") reco(; iteration = 3)) == 5.0
    @test (@test_logs (:warn, r"`weight` is skipped: Weight exists only with solver") reco(; weight = 3)) == 5.0
    # A solver that is none of the choices takes its own properties
    @test reco(; solver = FormFISTA(), iterations = 3, scale = 2) == 6.0
    err = caught(() -> reco(; iterations = "x", first = "y", regularization = "None"))
    @test err isa PlanErrors && [e.path for e in err.errors] == ["iterations", "first"]
    # Setting the form takes only its keys
    @test caught(() -> RecoForm(FormMod(), "form"; first = 3)) isa PlanErrors
    @test RecoForms(FormMod()) == [(name = "form", label = "Test", help = "A form for the tests.")]
    printed(width) = sprint(show, MIME"text/plain"(), RecoForms(FormMod()); context = (:limit => true, :displaysize => (24, width)))
    @test printed(80) == "1 form for FormMod\n  \"form\"  Test  A form for the tests."
    @test printed(30) == "1 form for FormMod\n  \"form\"  Test  A form for ..."
    @test RecoForms(FormMod()) isa AbstractVector && only(RecoForms(FormMod())).name == "form"
  end

  @testset "Replaced steps" begin
    entries = [FormEntry(:iterations, "solver.iterations"), FormEntry(:step, "solver.step"), FormEntry(:shape, "grid.shape")]
    form = RecoForm(RecoPlan(FormAlgo; grid = RecoPlan(FormGrid), solver = RecoPlan(FormFISTA)), entries)
    # The settings of the replaced step that the other one has are kept
    AIR.setkeywords!(form, Pair{Symbol, Any}[:solver => FormCGNR(), :iterations => 3, :shape => (4, 4)])
    @test build(form).solver == FormCGNR(iterations = 3)
    @test keys(form) == [:iterations, :shape] && keys(copy(form)) == [:iterations, :shape]
    # A setting whose step has another place is set by its name in the plan
    form = RecoForm(RecoPlan(FormAlgo; grid = RecoPlan(FormGrid), solver = RecoPlan(FormFISTA; weight = RecoPlan(FormWeight))),
                    [FormEntry(:value, "solver.weight.value"), FormEntry(:shape, "grid.shape")])
    AIR.setkeywords!(form, Pair{Symbol, Any}[:solver => FormWrapped(FormFISTA(weight = FormWeight())), :value => 7.0, :shape => (4, 4)])
    @test build(form).solver.inner.weight.value == 7.0
  end

  @testset "Entries and defaults" begin
    form = testform()
    # Independent of the choices, those of a choice are in its form
    solver = first(AIR.entries(form))
    @test solver.key == :solver
    fista = last(solver.choices[2])
    @test :step in [e.key for e in AIR.entries(fista)] && !haskey(form, :step)
    @test AIR.defaulttext(form, :scale) == "1.0" && AIR.defaulttext(fista, :step) == "0.5"
    @test isnothing(AIR.defaulttext(form, :step))
  end

  @testset "Help" begin
    form = testform()
    text(args...) = sprint(show, MIME"text/plain"(), AIR.help(args...))
    all = text(form)
    # The settings of all choices, not only of the one that is chosen
    @test AIR.choice(form, :solver) == "CGNR" && occursin("\"FISTA\"", all) && occursin("weight", all)
    @test count("\n    step\n", all) == 1 && occursin("Size of a step.", all)
    @test occursin("Exists only with solver = \"FISTA\".", text(form, :step))
    @test !occursin("Exists only", text(form, :solver))
    # By name
    @test text(FormMod(), "form") == all && text(FormMod(), "form", :step) == text(form, :step)
    @test AIR.help(FormMod()) == RecoForms(FormMod())
    @test caught(() -> AIR.help(form, :stepp)) isa PlanError
    # A key with two meanings is described for each, a shared one once
    meaning(help) = RecoForm(RecoPlan(FormCGNR), [FormEntry(:n, "iterations"; help)])
    methods(a, b) = RecoForm(RecoPlan(testform()), [FormEntry(:method, "solver"; choices = ["A" => meaning(a), "B" => meaning(b)])])
    @test count("Shared.", text(methods("Shared.", "Shared."))) == 1
    two = methods("First.", "Second.")
    @test occursin("with \"A\"", text(two)) && occursin("with \"B\"", text(two))
    @test occursin("First.", text(two, :n)) && occursin("Second.", text(two, :n))
    # Lines within the width of the display
    narrow = sprint(show, MIME"text/plain"(), AIR.help(form, :step); context = :displaysize => (24, 30))
    @test maximum(length, split(narrow, "\n")[2:end]) <= 30
  end

  @testset "Constructing" begin
    plan = RecoPlan(testform())
    @test_throws PlanError RecoForm(plan, [FormEntry(:a, "solver.a"; label = "A")])
    @test_throws ArgumentError RecoForm(plan, [FormEntry(:first; label = "A"), FormEntry(:b, "second"; label = "B",
                                                                                         aliases = [:first])])
    # Keys of different choices can exist together, and targets are not in the part that a choice exchanges
    nested(key) = RecoForm(RecoPlan(FormCGNR), [FormEntry(key, "iterations")])
    solver = FormEntry(:solver; choices = ["A" => nested(:n), "B" => nested(:n)])
    @test RecoForm(plan, [solver]) isa RecoForm
    @test_throws ArgumentError RecoForm(plan, [solver, FormEntry(:n, "first")])
    @test_throws ArgumentError RecoForm(plan, [FormEntry(:solver; choices = ["A" => nested(:solver)])])
    @test_throws ArgumentError RecoForm(plan, [solver, FormEntry(:m, "solver.iterations")])
    @test FormEntry(:first).label == "first"
    # The keyword of `reconstruct`
    @test_throws "`cache`" FormEntry(:cache, "first")
    @test_throws "`cache`" FormEntry("first"; aliases = ["cache"])
    @test_throws ArgumentError FormEntry(:a, ["first", "second"]; label = "A", choices = ["x" => FormCGNR()])
    # A wrong name for a property that takes any value
    form = RecoForm(RecoPlan(testform()), [FormEntry(:size, "grid.fov"; choices = ["Small" => (1, 1)])])
    @test caught(() -> form.size = "Smal").cause == "size must be one of \"Small\", got \"Smal\""
    @test endswith(caught(() -> form.size = "small").cause, "got \"small\". Did you mean \"Small\"?")
    # A type instead of an object
    form = testform()
    @test occursin("or an object of type", caught(() -> form.solver = 1).cause)
    @test endswith(caught(() -> form.solver = FormCGNR).cause, "got the type FormCGNR. Did you mean FormCGNR(...)?")
    # and with a list
    weights = RecoForm(RecoPlan(FormWeights), [FormEntry(:weights)])
    @test caught(() -> weights.weights = FormWeight()).cause == "weights must be a list, got FormWeight(1.0). Did you mean [FormWeight(1.0)]?"
    @test endswith(caught(() -> weights.weights = FormWeight).cause, "got the type FormWeight. Did you mean [FormWeight(...)]?")
    @test endswith(caught(() -> weights.weights = [FormWeight]).cause, "with the type FormWeight. Did you mean [FormWeight(...)]?")
    @test endswith(caught(() -> weights.weights = []).cause, "Use `missing` for the default")
    # Names of choices
    names = [FormEntry(:first; choices = [:low => 0.5, 2 => 20.0])]
    form = RecoForm(RecoPlan(testform()), names)
    for (name, value) in ((:low, 0.5), (2, 20.0), ("low", 0.5), (7.0, 7.0))
      form.first = name
      @test form.first == value
    end
    form.first = :low
    @test AIR.choice(form, :first) == "low"
    form = testform(formtext(RecoForm(RecoPlan(form), [FormEntry(:first; choices = [:low => 0.5, 2 => 20.0])])))
    form.first = 2
    @test form.first == 20.0 && AIR.choice(form, :first) === 2
    @test_throws ArgumentError FormEntry(:first; choices = [:low => 0.5, "low" => 1.0])
    @test_throws ArgumentError FormEntry(:first; choices = [3.5 => 30.0])
    form = RecoForm(plan, [FormEntry(:solver; label = "Solver", choices = ["Slow" => FormCGNR(iterations = 40)])])
    form[:solver] = "Slow"
    @test build(form).solver.iterations == 40
    text = sprint(show, MIME"text/plain"(), testform())
    # Settings of a choice are below it
    @test occursin("\n    iterations = 5", text) && occursin("\"CGNR\"", text) && !occursin("weight =", text)
    # Settings without a group first
    @test findfirst("voxel = ", text) < findfirst("\nSolver\n", text) < findfirst("iterations = ", text)
    @test occursin("Voxel size in mm", text)
    # Settings without value
    @test occursin("scale = 1.0 (default)", text) && occursin("smoothing = default", text)
    @test occursin("shape = missing (required)",
                   sprint(show, MIME"text/plain"(), RecoForm(RecoPlan(FormGrid), [FormEntry(:shape)])))
  end
end
