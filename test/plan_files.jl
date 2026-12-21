# Plan files: format, values, links, caches, custom lower/lift, caller's styles, strictness and migration

# Round trip of a single property of `M4Values`: all other properties stay missing
function valueroundtrip(name::Symbol, value)
  plan = RecoPlan(M4Values)
  setproperty!(plan, name, value)
  loaded = roundtrip(plan)
  return getproperty(loaded, name), loaded
end
sametyped(a, b) = deepeq(a, b)

# Values with a default of AIR: TOML natives, symbols, enums, `nothing`, vectors and tuples element by element, types
# and named functions by name
const M4_VALUE_CASES = Any[
  (:int, 42),
  (:float, -2.5),
  (:float32, 1.5f0),
  (:bool, true),
  (:str, "a \"quoted\"\nline \t with λ"),
  (:sym, :symbol),
  (:color, m4green),
  (:realtype, Float32),
  (:anytype, M4Pre),
  (:anytype, Int32),
  (:anytype, M4Types.Inner.M4SolverD),
  (:fn, m4_square),
  (:tup, (3, 2.5, "x")),
  (:ntup, (1, 2, 3)),
  (:nothingval, nothing),
  (:vec, Int64[]),
  (:vec, [4, 5, 6]),
  (:fvec, [1.0, 2.5]),
  (:syms, [:a, :b]),
  (:colors, [m4red, m4blue]),
  (:tuples, [(1, "a"), (2, "b")]),
  (:nested, [[1, 2], Int64[], [3]]),
]

# Values that the modality M4Mod saves with its own `lower` and `lift`
const M4_CUSTOM_CASES = Any[
  (:angle, M4Deg(90.0)),
  (:angles, [M4Deg(1.0), M4Deg(2.5)]),
  (:file, M4File("/local/a.sino", "a")),
  (:spec, M4Spec(3, "spec", [0.5, 0.25])),
  (:complex, ComplexF64(1.5, -2.0)),
  (:cvec, ComplexF32[1 + 2im, 3 - 4im]),
  (:shape, M4Square(2.0)),
  (:shapes, AbstractM4Shape[M4Circle(1.0), M4Square(3.0)]),
]

function customroundtrip(name::Symbol, value)
  plan = RecoPlan(M4Custom)
  setproperty!(plan, name, value)
  loaded = roundtrip(plan)
  return getproperty(loaded, name), loaded
end

@testset "Plan files" begin
  @testset "Header and plan table" begin
    text = savetext(m4_plan())
    @test headlines(text) == ["modality = \"M4Mod\"", "format = 1", "syntax = 1"]
    dict = TOML.parse(text)
    @test dict["modality"] == "M4Mod"
    @test dict["format"] == 1
    @test dict["syntax"] == 1
    @test dict["plan"]["_type"] == m4name("M4Algo")
    @test dict["plan"]["pre"]["_type"] == m4name("M4Pre")
    @test dict["plan"]["pre"]["frames"] == [1, 2, 3]
    @test dict["plan"]["solver"]["_type"] == m4name("M4SolverA")
    @test dict["plan"]["scale"] == 2.0
    # No tags of other formats
    @test !occursin("_module", text)
    @test !occursin("RecoPlan{", text)
    # Default formatversion and modalityname
    @test AIR.formatversion(M4Mod()) == 1
    @test AIR.modalityname(M4Mod()) == "M4Mod"
    @test AIR.formatversion(M4MigMod()) == 3
    @test TOML.parse(savetext(m4_plan(), M4MigMod()))["format"] == 3
  end

  @testset "A modality with its own name" begin
    text = savetext(m4_plan(), M4Named())
    @test TOML.parse(text)["modality"] == "named-modality"
    @test loadtext(text, M4Named()) isa RecoPlan{M4Algo}
    err = caught(() -> loadtext(text, M4Mod()))
    @test err isa PlanError
    @test occursin("named-modality", errtext(err))
  end

  @testset "Files and IO" begin
    plan = m4_plan()
    dir = mktempdir()
    file = joinpath(dir, "plan.toml")
    savePlan(file, plan, M4Mod())
    @test read(file, String) == savetext(plan)
    loaded = loadPlan(file, M4Mod())
    @test loaded isa RecoPlan{M4Algo}
    @test loaded.pre.frames == [1, 2, 3]
    open(file) do io
      @test loadPlan(io, M4Mod()).scale == 2.0
    end
  end

  @testset "Round trip of a plan" begin
    algo = m4_algo()
    loaded = roundtrip(toPlan(algo))
    @test loaded isa RecoPlan{M4Algo}
    @test loaded.pre isa RecoPlan{M4Pre}
    @test loaded.solver isa RecoPlan{M4SolverA}
    @test loaded.pre.frames == [1, 2, 3]
    @test loaded.pre.numAverages == 2
    @test loaded.solver.iterations == 4
    @test loaded.scale == 2.0
    @test AbstractTrees.parent(loaded.pre) === loaded
    @test savetext(loaded) == savetext(toPlan(algo))
    @test reconstruct(build(loaded), 1.0) == reconstruct(m4_algo(), 1.0)
    # A solver type of a submodule, not exported
    inner = roundtrip(m4_plan(solver = M4Types.Inner.M4SolverD(iterations = 9)))
    @test inner.solver isa RecoPlan{M4Types.Inner.M4SolverD}
    @test inner.solver.iterations == 9
    @test savedict(inner)["plan"]["solver"]["_type"] == m4name("Inner.M4SolverD")
  end

  @testset "Nested algorithms" begin
    algo = M4Two(first = m4_algo(), second = m4_algo(frames = [1], scale = 0.5, solver = M4SolverB(iterations = 1)))
    loaded = roundtrip(toPlan(algo))
    @test loaded.first isa RecoPlan{M4Algo}
    @test loaded.second.solver isa RecoPlan{M4SolverB}
    @test loaded.second.scale == 0.5
    @test reconstruct(build(loaded), 2.0) == reconstruct(algo, 2.0)
  end

  @testset "Vectors of parameters" begin
    steps = M4Steps(steps = AbstractM4Params[M4Pre(frames = [1]), M4SolverA(iterations = 3)], label = "two")
    plan = toPlan(M4ParamAlgo(params = steps))
    loaded = roundtrip(plan)
    @test loaded.params.steps[1] isa RecoPlan{M4Pre}
    @test loaded.params.steps[2] isa RecoPlan{M4SolverA}
    @test getpath(loaded, "params.steps[2].iterations") == 3
    @test getpath(loaded, "params.steps[1].frames") == [1]
    @test loaded.params.label == "two"
    @test AbstractTrees.parent(loaded.params.steps[1]) === loaded.params
    built = build(loaded)
    @test deepeq(built.params.steps[2], M4SolverA(iterations = 3))
  end

  @testset "Values with a default of AIR" begin
    for (name, value) in M4_VALUE_CASES
      @testset "$name = $(repr(value))" begin
        result = try
          valueroundtrip(name, value)
        catch err
          err
        end
        @test !(result isa Exception)
        if !(result isa Exception)
          loaded, plan = result
          @test sametyped(loaded, value)
          @test !ismissing(plan, name)
          # Only the set property is written
          @test count(n -> !ismissing(plan, n), propertynames(plan)) == 1
        end
      end
    end
    # Natives as they are, symbols and enums as strings, types and functions by name, tuples as arrays
    d = savedict(RecoPlan(M4Values; int = 3, str = "s", sym = :x, color = m4blue, vec = [1, 2], realtype = Float32,
      anytype = M4Pre, fn = m4_square, tup = (1, 2.0, "3")))["plan"]
    @test d["int"] == 3
    @test d["str"] == "s"
    @test d["sym"] == "x"
    @test d["color"] == "m4blue"
    @test d["vec"] == [1, 2]
    @test d["realtype"] == "Float32"
    @test d["anytype"] == m4name("M4Pre")
    @test d["fn"] == m4name("m4_square")
    @test d["tup"] == [1, 2.0, "3"]
    # Functions of Base are not in the registered modules
    for (name, f) in ((:fn, identity), (:fn, sum))
      err = caught(() -> valueroundtrip(name, f))
      @test err isa ArgumentError
      @test occursin(string(name), errtext(err))
    end
    # They are with Base added to the registry
    AIR.addmodule!(M4BaseMod(), Base)
    for f in (identity, sum)
      plan = RecoPlan(M4Values; fn = f)
      @test roundtrip(plan, M4BaseMod()).fn === f
    end
    # A type outside the registered modules is not saved
    err = caught(() -> valueroundtrip(:anytype, M4Other.M4Foreign))
    @test err isa ArgumentError
    @test occursin("anytype", errtext(err))
    # A whole plan with all values
    plan = RecoPlan(M4ParamAlgo; params = RecoPlan(M4Values; int = 1, float32 = 2.0f0, bool = true, color = m4blue,
      realtype = Float32, fn = m4_square, tup = (1, 2.0, "3"), vec = [1, 2], syms = [:s], tuples = [(1, "a")]))
    loaded = roundtrip(plan)
    @test deepeq(build(loaded).params, build(plan).params)
    @test savetext(loaded) == savetext(plan)
  end

  @testset "Values with lower and lift of the modality" begin
    for (name, value) in M4_CUSTOM_CASES
      @testset "$name = $(repr(value))" begin
        result = try
          customroundtrip(name, value)
        catch err
          err
        end
        @test !(result isa Exception)
        result isa Exception || @test sametyped(result[1], value)
      end
    end
    plan = RecoPlan(M4Custom; angle = M4Deg(90.0), angles = [M4Deg(1.0), M4Deg(2.5)], complex = 1.0 + 2.0im,
      spec = M4Spec(2, "s", [1.0]), shapes = AbstractM4Shape[M4Circle(1.0), M4Square(3.0)])
    dict = savedict(plan)["plan"]
    @test dict["angle"] == "90.0 deg"
    # Vectors element by element with the modality's methods
    @test dict["angles"] == ["1.0 deg", "2.5 deg"]
    @test dict["complex"] == [1.0, 2.0]
    @test dict["spec"] == Dict("n" => 2, "name" => "s", "weights" => [1.0])
    # Elements of an abstract element type with the type tags of AIR
    @test dict["shapes"] == [Dict("_type" => m4name("M4Circle"), "_value" => Dict("r" => 1.0)),
                             Dict("_type" => m4name("M4Square"), "_value" => Dict("a" => 3.0))]
    loaded = roundtrip(plan)
    @test loaded.shapes isa Vector{AbstractM4Shape}
    @test sametyped(loaded.shapes[2], M4Square(3.0))
    @test loaded.angles isa Vector{M4Deg}
    # The same values without the modality's methods cannot be saved
    err = caught(() -> savetext(RecoPlan(M4Custom; angle = M4Deg(1.0)), M4Named()))
    @test err isa ArgumentError
    @test occursin("angle", errtext(err))
  end

  @testset "Value type tags" begin
    tagged(T, value) = Dict("_type" => T, "_value" => value)
    circle(r) = tagged(m4name("M4Circle"), Dict("r" => r))
    square(a) = tagged(m4name("M4Square"), Dict("a" => a))

    @testset "Tags for Union, abstract, Any and free type parameters" begin
      plan = RecoPlan(M4Tagged; union = "u", maybe = M4Circle(2.0), shape = M4Square(3.0), any = :s, real = 1.5f0)
      d = savedict(plan)["plan"]
      @test d["union"] == tagged("String", "u")
      @test d["maybe"] == circle(2.0)
      @test d["shape"] == square(3.0)
      @test d["any"] == tagged("Symbol", "s")
      @test d["real"] == tagged("Float32", 1.5)
      loaded = roundtrip(plan)
      for name in (:union, :maybe, :shape, :any, :real)
        @test sametyped(getproperty(loaded, name), getproperty(plan, name))
      end
      @test roundtrip(RecoPlan(M4Tagged; union = 3)).union === 3
      @test isnothing(roundtrip(RecoPlan(M4Tagged; maybe = nothing)).maybe)
      # A free type parameter with a struct and with a symbol
      for (window, saved) in ((M4Circle(0.5), circle(0.5)), (:hann, tagged("Symbol", "hann")))
        plan = RecoPlan(M4Tagged; window = window)
        @test savedict(plan)["plan"]["window"] == saved
        loaded = roundtrip(plan)
        @test sametyped(loaded.window, window)
        @test build(loaded) isa M4Tagged{typeof(window)}
      end
    end

    @testset "No tags for concrete declared types" begin
      d = savedict(RecoPlan(M4Tagged; circle = M4Circle(2.0)))["plan"]
      @test d["circle"] == Dict("r" => 2.0)
      d = savedict(RecoPlan(M4Values; int = 1, sym = :x, color = m4blue, tup = (1, 2.0, "3"), vec = [1],
        tuples = [(1, "a")], nothingval = nothing))["plan"]
      @test d == Dict("_type" => m4name("M4Values"), "int" => 1, "sym" => "x", "color" => "m4blue",
        "tup" => [1, 2.0, "3"], "vec" => [1], "tuples" => [[1, "a"]], "nothingval" => Dict())
    end

    @testset "Elements of vectors and tuples" begin
      plan = RecoPlan(M4Tagged; shapes = AbstractM4Shape[M4Circle(1.0), M4Square(2.0)], reals = Real[1, 2.5f0],
        pair = (M4Square(1.0), 2), any = Any[1, :a])
      d = savedict(plan)["plan"]
      @test d["shapes"] == [circle(1.0), square(2.0)]
      @test d["reals"] == [tagged("Int64", 1), tagged("Float32", 2.5)]
      @test d["pair"] == [square(1.0), tagged("Int64", 2)]
      # A vector as a value of `Any`: the vector tagged, its elements by its element type
      @test d["any"]["_value"] == [tagged("Int64", 1), tagged("Symbol", "a")]
      loaded = roundtrip(plan)
      for name in (:shapes, :reals, :pair, :any)
        @test sametyped(getproperty(loaded, name), getproperty(plan, name))
      end
      vec = roundtrip(RecoPlan(M4Tagged; any = [1, 2])).any
      @test vec isa Vector{Int64}
      @test vec == [1, 2]
    end

    @testset "lift receives a concrete type" begin
      empty!(M4_LIFTED)
      frame = M4Frame(M4Circle(3.0), (2, 3), [0.5])
      plan = RecoPlan(M4Tagged; window = M4Square(4.0), maybe = M4Circle(1.0), shape = M4Square(1.0),
        any = M4Circle(2.0), shapes = AbstractM4Shape[M4Circle(1.0)], pair = (M4Circle(1.0), 1), frame = frame)
      loaded = roundtrip(plan)
      @test sametyped(build(loaded), build(plan))
      @test issetequal(M4_LIFTED, [M4Circle, M4Square, M4Frame])
      @test all(isconcretetype, M4_LIFTED)
    end

    @testset "Untagged values of non-concrete properties" begin
      base = savedict(RecoPlan(M4Tagged; circle = M4Circle(1.0)))
      cases = (("window", "hann"), ("union", 3), ("maybe", Dict{String, Any}()), ("shape", Dict("a" => 1.0)),
               ("any", "abc"), ("real", 1.5))
      for (name, raw) in cases
        d = deepcopy(base)
        d["plan"][name] = raw
        err = caught(() -> loadtext(tomltext(d)))
        @test err isa PlanError
        @test pathis(err, name)
      end
      for (name, raw) in (("shapes", [Dict("a" => 1.0)]), ("pair", [Dict("a" => 1.0), 2]))
        d = deepcopy(base)
        d["plan"][name] = raw
        err = caught(() -> loadtext(tomltext(d)))
        @test err isa PlanError
        @test pathis(err, name) || pathis(err, name * "[1]")
      end
    end

    @testset "Tags outside the registered modules" begin
      base = savedict(RecoPlan(M4Tagged; any = M4Circle(1.0), shape = M4Circle(1.0)))
      M4_EVALUATED[] = false
      for name in (othername("M4Other", "M4Foreign"), "Main.M4_EVALUATED", "Base.Filesystem.rm",
                   "Main.M4_EVALUATED[] = true", "(Main.M4_EVALUATED[] = true; Int64)")
        d = deepcopy(base)
        d["plan"]["any"] = tagged(name, Dict("x" => 1))
        err = caught(() -> loadtext(tomltext(d)))
        @test err isa PlanError
        @test pathis(err, "any") || pathis(err, "any._type")
      end
      @test !M4_EVALUATED[]
      # A registered type that is not of the declared type
      d = deepcopy(base)
      d["plan"]["shape"] = tagged("Int64", 1)
      err = caught(() -> loadtext(tomltext(d)))
      @test err isa PlanError
      @test pathis(err, "shape") || pathis(err, "shape._type")
    end

    @testset "Keys of AIR in lowered values" begin
      err = caught(() -> savetext(RecoPlan(M4Tagged; circle = M4Circle(1.0)), M4Underscore(M4Mod())))
      @test err isa ArgumentError
      @test occursin("circle", errtext(err))
      @test occursin("_", errtext(err))
    end

    @testset "Structs by their fields with StructUtils" begin
      frame = M4Frame(M4Circle(3.0), (2, 3), [0.5, 0.25])
      plan = RecoPlan(M4Tagged; frame = frame, any = frame, shape = M4Square(1.0))
      text = savetext(plan)
      d = TOML.parse(text)["plan"]
      @test d["frame"] == Dict("circle" => Dict("r" => 3.0), "size" => [2, 3], "weights" => [0.5, 0.25])
      @test d["any"] == tagged(m4name("M4Frame"), d["frame"])
      loaded = loadtext(text)
      @test sametyped(loaded.frame, frame)
      @test sametyped(loaded.any, frame)
      @test sametyped(loaded.shape, M4Square(1.0))
      @test savetext(loaded) == text
    end

    @testset "testplans compares the types of the loaded values" begin
      file = joinpath(M4_LOSSY_DIR, "lossy.toml")
      lossytext(content) = """
        modality = "M4Lossy"
        format = 1
        syntax = 1

        [plan]
        _type = "$(m4name("M4Tagged"))"

        [plan.box]
        content = $(repr(content))
        """
      # The content is read as a string after saving: the files are equal, the types not
      write(file, lossytext(2))
      err = caught(() -> AIR.testplans(M4Lossy()))
      @test err isa ArgumentError
      @test occursin("box", errtext(err))
      write(file, lossytext("2"))
      @test AIR.testplans(M4Lossy())
      rm(file)
    end
  end

  @testset "Values that cannot be saved" begin
    function saveerror(name, value)
      plan = RecoPlan(M4ParamAlgo; params = RecoPlan(M4Values))
      setproperty!(plan.params, name, value)
      return caught(() -> savetext(plan))
    end
    offset = 1
    cases = Any[(:anyval, x -> x + offset), (:fn, x -> 2x), (:anyval, M4Other.M4Foreign(1)), (:anyval, [x -> x]),
                (:plain, M4Plain(1)), (:range, 1:3), (:matrix, ones(2, 2)), (:real, 1 // 2)]
    for (name, value) in cases
      @testset "$name = $(typeof(value))" begin
        err = saveerror(name, value)
        @test err isa ArgumentError
        @test occursin(string(name), errtext(err))
      end
    end
    # Complex numbers have methods of M4Mod only
    err = caught(() -> savetext(RecoPlan(M4Values; complex = 1.0im), M4Named()))
    @test err isa ArgumentError
    @test occursin("complex", errtext(err))
    # The message names the methods to define
    err = saveerror(:plain, M4Plain(1))
    @test occursin("lower", errtext(err))
    @test occursin("lift", errtext(err))
    @test occursin("M4Plain", errtext(err))
    if !isnothing(CACHE_JLARRAYS)
      err = saveerror(:absvec, CACHE_JLARRAYS.JLArray(Float32[1, 2]))
      @test err isa ArgumentError
      @test occursin("absvec", errtext(err))
    end
    # Nothing is written to a file when saving fails
    plan = RecoPlan(M4ParamAlgo; params = RecoPlan(M4Values; anyval = x -> x))
    file = joinpath(mktempdir(), "failed.toml")
    @test caught(() -> savePlan(file, plan, M4Mod())) isa ArgumentError
    @test !isfile(file) || isempty(read(file, String))
  end

  @testset "Missing properties are not written" begin
    plan = RecoPlan(M4Algo)
    plan.pre = RecoPlan(M4Pre; frames = [1, 2])
    dict = savedict(plan)
    @test !haskey(dict["plan"], "solver")
    @test !haskey(dict["plan"], "scale")
    @test haskey(dict["plan"]["pre"], "frames")
    @test !haskey(dict["plan"]["pre"], "numAverages")
    text = savetext(plan)
    @test !occursin("numAverages", text)
    @test !occursin("missing", text)
    loaded = roundtrip(plan)
    @test ismissing(loaded.solver)
    @test ismissing(loaded, :scale)
    @test ismissing(loaded.pre, :numAverages)
    @test loaded.pre.frames == [1, 2]
  end

  @testset "Links" begin
    plan = m4_plan()
    # Derived: saved as its link only
    plan.pre.numAverages = missing
    link!(m4_count, plan.pre, :numAverages, plan.pre, :frames)
    # Set: saved with its value and its link, a source in another subtree
    link!(m4_count, plan.solver, :iterations, plan.pre, :frames)
    plan.solver.iterations = 10
    # Several sources, derived at the root
    plan.scale = missing
    link!(m4_sum, plan, :scale, (plan.pre, :frames), (plan.solver, :iterations))
    @test isderived(plan.pre, :numAverages)
    @test !isderived(plan.solver, :iterations)
    @test isderived(plan, :scale)

    text = savetext(plan)
    dict = TOML.parse(text)
    pre = dict["plan"]["pre"]
    @test !haskey(pre, "numAverages")
    @test pre["_links"]["numAverages"] == Dict("fn" => m4name("m4_count"), "sources" => ["frames"])
    solver = dict["plan"]["solver"]
    @test solver["iterations"] == 10
    @test solver["_links"]["iterations"] == Dict("fn" => m4name("m4_count"), "sources" => ["^.pre.frames"])
    @test !haskey(dict["plan"], "scale")
    @test dict["plan"]["_links"]["scale"] ==
          Dict("fn" => m4name("m4_sum"), "sources" => ["pre.frames", "solver.iterations"])

    loaded = loadtext(text)
    @test isderived(loaded.pre, :numAverages)
    @test loaded.pre.numAverages == 3
    @test !isderived(loaded.solver, :iterations)
    @test loaded.solver.iterations == 10
    @test isderived(loaded, :scale)
    @test loaded.scale == 16.0
    # The links work in the loaded plan
    loaded.pre.frames = [5]
    @test loaded.pre.numAverages == 1
    @test loaded.solver.iterations == 10
    @test loaded.scale == 15.0
    loaded.solver.iterations = missing
    @test isderived(loaded.solver, :iterations)
    @test loaded.solver.iterations == 1
    @test loaded.scale == 6.0
    @test savetext(roundtrip(plan)) == text
  end

  @testset "Links in vectors of parameters" begin
    steps = M4Steps(steps = AbstractM4Params[M4Pre(frames = [1, 2]), M4SolverA()])
    plan = toPlan(M4ParamAlgo(params = steps))
    plan.params.steps[2].iterations = missing
    link!(m4_count, plan.params.steps[2], :iterations, plan.params.steps[1], :frames)
    loaded = roundtrip(plan)
    @test isderived(loaded.params.steps[2], :iterations)
    @test loaded.params.steps[2].iterations == 2
    loaded.params.steps[1].frames = [1, 2, 3]
    @test loaded.params.steps[2].iterations == 3
  end

  @testset "Links that cannot be saved" begin
    plan = m4_plan()
    plan.pre.numAverages = missing
    link!(frames -> length(frames), plan.pre, :numAverages, plan.pre, :frames)
    err = caught(() -> savetext(plan))
    @test err isa Union{ArgumentError, PlanError}
    @test occursin("numAverages", errtext(err))
    # A closure in a subplan
    two = toPlan(M4Two(first = m4_algo(), second = m4_algo()))
    offset = 1
    link!(frames -> length(frames) + offset, two.second.solver, :iterations, two.second.pre, :frames)
    err = caught(() -> savetext(two))
    @test err isa Union{ArgumentError, PlanError}
    @test occursin("iterations", errtext(err))
    # A function of Base, which is not a registered module
    plan = m4_plan()
    link!(length, plan.solver, :iterations, plan.pre, :frames)
    err = caught(() -> savetext(plan))
    @test err isa Union{ArgumentError, PlanError}
    @test occursin("iterations", errtext(err))
    # A named function outside the registered modules
    plan = m4_plan()
    link!(pt_count, plan.solver, :iterations, plan.pre, :frames)
    err = caught(() -> savetext(plan))
    @test err isa Union{ArgumentError, PlanError}
    @test occursin("iterations", errtext(err))
    # Without the link, saving works
    unlink!(plan.solver, :iterations)
    @test isnothing(caught(() -> savetext(plan)))
  end

  @testset "Cache sizes" begin
    plan = m4_plan()
    @test !haskey(savedict(plan), "caches") || isempty(savedict(plan)["caches"])
    cachesize!(plan, :m4_operator, 3)
    cachesize!(plan, :other, 0)
    text = savetext(plan)
    dict = TOML.parse(text)
    @test dict["caches"] == Dict("m4_operator" => 3, "other" => 0)
    @test occursin(r"^\[caches\]"m, text)
    loaded = loadtext(text)
    @test savetext(loaded) == text
    reconstruct(build(loaded), 1.0)
    @test cacheinfo(loaded, :m4_operator).maxsize == 3
    @test TOML.parse(savetext(roundtrip(loaded)))["caches"]["m4_operator"] == 3
  end

  @testset "A caller's style" begin
    @test AbstractPlanStyle <: StructUtils.StructStyle
    @test AbstractModality <: AbstractPlanStyle
    params = M4Custom(angle = M4Deg(45.0), file = M4File("/local/abc.sino", "abc"), frames = [1, 2])
    plan = toPlan(M4ParamAlgo(params = params))
    text = savetext(plan)
    # Same file with either style
    @test savetext(plan, M4Server(M4Mod())) == text
    @test TOML.parse(text)["plan"]["params"]["file"] == Dict("path" => "/local/abc.sino", "id" => "abc")
    # The modality's lift without the style
    @test loadtext(text).params.file == M4File("/local/abc.sino", "abc")
    # The style's lift, falling back to the modality (M4Deg) and to AIR (frames)
    loaded = loadtext(text, M4Server(M4Mod()))
    @test loaded.params.file == M4File("/server/abc.sino", "abc")
    @test loaded.params.angle == M4Deg(45.0)
    @test loaded.params.frames == [1, 2]
    @test loaded.scale == 1.0
    # A style with its own lower: the header comes from the modality
    written = savetext(plan, M4Writer(M4Mod()))
    @test headlines(written) == headlines(text)
    wdict = TOML.parse(written)
    @test wdict["plan"]["params"]["file"] == Dict("path" => "", "id" => "abc")
    @test wdict["plan"]["params"]["angle"] == "45.0 deg"
    @test loadtext(written, M4Server(M4Mod())).params.file == M4File("/server/abc.sino", "abc")
    # Files with a style
    file = joinpath(mktempdir(), "style.toml")
    savePlan(file, plan, M4Server(M4Mod()))
    @test loadPlan(file, M4Server(M4Mod())).params.file.path == "/server/abc.sino"
  end

  @testset "Strictness" begin
    base = savedict(m4_plan())
    edited(f) = (d = deepcopy(base); f(d); tomltext(d))
    loaderror(text, style = M4Mod()) = caught(() -> loadtext(text, style))

    @testset "Unknown property" begin
      err = loaderror(edited(d -> d["plan"]["pre"]["bogus"] = 1))
      @test err isa PlanError
      @test pathis(err, "pre.bogus") || (pathis(err, "pre") && occursin("bogus", errtext(err)))
      err = loaderror(edited(d -> d["plan"]["bogus"] = 1))
      @test err isa PlanError
      @test pathis(err, "bogus") || (pathis(err, "") && occursin("bogus", errtext(err)))
      err = loaderror(edited(d -> d["plan"]["pre"]["_links"] = Dict("bogus" => Dict("fn" => m4name("m4_count"),
        "sources" => ["frames"]))))
      @test err isa PlanError
      @test occursin("bogus", errtext(err))
    end

    @testset "Unknown type" begin
      err = loaderror(edited(d -> d["plan"]["pre"]["_type"] = m4name("M4Nonexistent")))
      @test err isa PlanError
      @test pathis(err, "pre") || pathis(err, "pre._type")
      @test occursin("M4Nonexistent", errtext(err))
      err = loaderror(edited(d -> d["plan"]["_type"] = m4name("M4Nonexistent")))
      @test err isa PlanError
      @test pathis(err, "") || pathis(err, "_type")
    end

    @testset "Type outside the registered modules" begin
      for name in (othername("M4Other", "M4Foreign"), othername("M4Extra", "M4SolverC"), "Base.Dict")
        err = loaderror(edited(d -> d["plan"]["solver"]["_type"] = name))
        @test err isa PlanError
        @test pathis(err, "solver") || pathis(err, "solver._type")
      end
      # A type or function value outside the registered modules
      text = savetext(RecoPlan(M4Values; anytype = M4Pre, fn = m4_square))
      err = loaderror(replace(text, m4name("M4Pre") => othername("M4Other", "M4Foreign")))
      @test err isa PlanError
      @test pathis(err, "anytype")
      err = loaderror(replace(text, "\"" * m4name("m4_square") => "\"Base.Filesystem.rm"))
      @test err isa PlanError
      @test pathis(err, "fn")
      # A link function outside the registered modules
      err = loaderror(edited(d -> d["plan"]["pre"]["_links"] = Dict("numAverages" =>
        Dict("fn" => othername("M4Other", "nofunction"), "sources" => ["frames"]))))
      @test err isa PlanError
      # Functions of Base are not registered: a file cannot call `Base.eval` through links
      M4_EVALUATED[] = false
      text = edited() do d
        d["plan"]["pre"] = Dict{String, Any}("_type" => m4name("M4Values"),
          "str" => "Main.M4_EVALUATED[] = true; 1",
          "_links" => Dict("anyval" => Dict("fn" => "Base.Meta.parse", "sources" => ["str"]),
                           "real" => Dict("fn" => "Base.eval", "sources" => ["anyval"])))
        d["plan"]["_type"] = m4name("M4ParamAlgo")
        d["plan"]["params"] = pop!(d["plan"], "pre")
        delete!(d["plan"], "solver")
      end
      err = loaderror(text)
      @test err isa PlanError
      @test !M4_EVALUATED[]
    end

    @testset "Value of the wrong type" begin
      err = loaderror(edited(d -> d["plan"]["pre"]["frames"] = "abc"))
      @test err isa PlanError
      @test pathis(err, "pre.frames")
      err = loaderror(edited(d -> d["plan"]["scale"] = "high"))
      @test err isa PlanError
      @test pathis(err, "scale")
      err = loaderror(edited(d -> d["plan"]["solver"]["iterations"] = 2.5))
      @test err isa PlanError
      @test pathis(err, "solver.iterations")
      # In a vector of parameters
      steps = M4Steps(steps = AbstractM4Params[M4Pre(frames = [1]), M4SolverA(iterations = 3)])
      dict = savedict(toPlan(M4ParamAlgo(params = steps)))
      dict["plan"]["params"]["steps"][2]["iterations"] = "three"
      err = loaderror(tomltext(dict))
      @test err isa PlanError
      @test pathis(err, "params.steps[2].iterations")
      # An error in the modality's lift
      text = savetext(RecoPlan(M4Custom; angle = M4Deg(1.0)))
      err = loaderror(replace(text, "1.0 deg" => "one deg"))
      @test err isa PlanError
      @test pathis(err, "angle")
      # An enum value that does not exist
      text = savetext(RecoPlan(M4Values; color = m4green))
      err = loaderror(replace(text, "m4green" => "m4purple"))
      @test err isa PlanError
      @test pathis(err, "color")
    end

    @testset "File of another modality" begin
      err = loaderror(edited(d -> d["modality"] = "OtherModality"))
      @test err isa PlanError
      @test occursin("OtherModality", errtext(err))
      @test occursin("M4Mod", errtext(err))
    end

    @testset "Format newer than the package" begin
      err = loaderror(edited(d -> d["format"] = 2))
      @test err isa PlanError
      @test occursin("format", lowercase(errtext(err)))
      err = loaderror(edited(d -> d["syntax"] = 99))
      @test err isa PlanError
      @test occursin("syntax", lowercase(errtext(err)))
    end

    @testset "Missing header" begin
      for key in ("modality", "format", "syntax")
        err = loaderror(edited(d -> delete!(d, key)))
        @test err isa PlanError
        @test occursin(key, errtext(err))
      end
      # A file without any header, as written by older versions
      noheader = Dict{String, Any}("plan" => base["plan"])
      err = loaderror(tomltext(noheader))
      @test err isa PlanError
      @test occursin("header", lowercase(errtext(err)))
      old = """
      _module = "Main"
      _type = "RecoPlan{M4Algo}"
      scale = 1.0

      [pre]
      _module = "Main"
      _type = "RecoPlan{M4Pre}"
      frames = [1, 2]
      """
      err = loaderror(old)
      @test err isa PlanError
      @test occursin("header", lowercase(errtext(err)))
    end

    @testset "A file without a plan" begin
      err = loaderror(edited(d -> delete!(d, "plan")))
      @test err isa PlanError
    end
  end

  @testset "Migration" begin
    # Format 1: the preprocessing type was `M4OldPre` with the property `nframes`
    # Format 2: the type is `M4Pre`, the property still `nframes`
    # Format 3: the property is `frames`
    old = m4name("M4OldPre")
    new = m4name("M4Pre")
    @eval function AIR.migrate(::M4MigMod, ::Val{1}, dict)
      push!(M4_MIGRATIONS, 1)
      AIR.renametype!(dict, $old => $new)
      return dict
    end
    @eval function AIR.migrate(::M4MigMod, ::Val{2}, dict)
      push!(M4_MIGRATIONS, 2)
      AIR.renameproperty!(dict, $new, "nframes" => "frames")
      return dict
    end
    current = savedict(m4_plan(), M4MigMod())
    @test current["format"] == 3
    function version(n)
      d = deepcopy(current)
      d["format"] = n
      pre = d["plan"]["pre"]
      if n <= 2
        pre["nframes"] = pop!(pre, "frames")
      end
      if n == 1
        pre["_type"] = old
      end
      return tomltext(d)
    end
    for (n, calls) in ((1, [1, 2]), (2, [2]), (3, Int[]))
      empty!(M4_MIGRATIONS)
      loaded = loadtext(version(n), M4MigMod())
      @test M4_MIGRATIONS == calls
      @test loaded.pre isa RecoPlan{M4Pre}
      @test loaded.pre.frames == [1, 2, 3]
      @test loaded.pre.numAverages == 2
      @test savedict(loaded, M4MigMod()) == current
    end
    # A format newer than the modality's
    err = caught(() -> loadtext(version(3) |> t -> replace(t, "format = 3" => "format = 4"), M4MigMod()))
    @test err isa PlanError
    # The helpers on nested plans and vectors of parameters
    steps = M4Steps(steps = AbstractM4Params[M4Pre(frames = [1]), M4Pre(frames = [2])])
    d = savedict(toPlan(M4ParamAlgo(params = steps)))
    for s in d["plan"]["params"]["steps"]
      s["_type"] = old
      s["nframes"] = pop!(s, "frames")
    end
    AIR.renametype!(d, old => new)
    AIR.renameproperty!(d, new, "nframes" => "frames")
    loaded = loadtext(tomltext(d))
    @test getpath(loaded, "params.steps[1].frames") == [1]
    @test getpath(loaded, "params.steps[2].frames") == [2]
    # renameproperty! touches only tables of the given type
    d = savedict(toPlan(M4ParamAlgo(params = M4Steps(steps = AbstractM4Params[M4Pre(), M4SolverA()]))))
    AIR.renameproperty!(d, m4name("M4SolverA"), "iterations" => "its")
    @test haskey(d["plan"]["params"]["steps"][2], "its")
    @test !haskey(d["plan"]["params"]["steps"][2], "iterations")
    @test haskey(d["plan"]["params"]["steps"][1], "numAverages")
  end
end
