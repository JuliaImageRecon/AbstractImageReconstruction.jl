# Plan files: format, values, links, caches, custom lower/lift, caller's styles, strictness and migration

# Round trip of a single property of `M4Values`: all other properties stay missing
function valueroundtrip(name::Symbol, value)
  plan = RecoPlan(M4Values)
  setproperty!(plan, name, value)
  loaded = roundtrip(plan)
  return getproperty(loaded, name), loaded
end
sametyped(a, b) = deepeq(a, b)

const M4_VALUE_CASES = Any[
  (:int, 42),
  (:float32, 1.5f0),
  (:complex, ComplexF64(1.5, -2.0)),
  (:cvec, ComplexF32[1 + 2im, 3 - 4im]),
  (:str, "a \"quoted\"\nline"),
  (:sym, :symbol),
  (:color, m4green),
  (:realtype, Float32),
  (:anytype, M4Pre),
  (:anytype, Int32),
  (:fn, m4_square),
  (:urange, 2:7),
  (:anyval, Base.OneTo(3)),
  (:anyval, LinRange(0.0, 1.0, 5)),
  (:anyval, 1:2:9),
  (:srange, 0.0:0.5:2.0),
  (:tup, (3, 2.5, "x")),
  (:ntup, (1, 2, 3)),
  (:nt, (a = 3, b = "b")),
  (:ntabstract, (x = 1.5, y = "y", z = :z)),
  (:opt, 2.5),
  (:opt, nothing),
  (:vec, Int64[]),
  (:vec, [4, 5, 6]),
  (:matrix, [1.0 2.0 3.0; 4.0 5.0 6.0]),
  (:cube, reshape(collect(1:24), 2, 3, 4)),
  (:spec, M4Spec(3, "spec", [0.5, 0.25])),
  # Values of abstract declared types keep their type
  (:real, 2.5),
  (:real, Int32(3)),
  (:anyval, Int32(7)),
  (:anyval, "text"),
  (:anyval, :sym),
  (:anyval, [1, 2]),
  (:anyval, (1, "a")),
  (:anyval, M4Spec(1, "any", Float64[])),
  (:anyval, m4blue),
  (:anyval, ComplexF32(1, 2)),
  (:absvec, Float32[1, 2]),
  (:absvec, 1:3),
]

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

  @testset "Values" begin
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
    # Functions of Base are not in the registered modules
    for (name, f) in ((:fn, identity), (:anyval, sum))
      err = caught(() -> valueroundtrip(name, f))
      @test err isa ArgumentError
      @test occursin(string(name), errtext(err))
    end
    # They are with Base added to the registry
    AIR.addmodule!(M4BaseMod(), Base)
    for (name, f) in ((:fn, identity), (:anyval, sum))
      plan = RecoPlan(M4Values)
      setproperty!(plan, name, f)
      @test getproperty(roundtrip(plan, M4BaseMod()), name) === f
    end
    # Rationals, and a zero denominator in a file
    for value in (1 // 2, Int32(-3) // Int32(4))
      @test sametyped(valueroundtrip(:real, value)[1], value)
      @test sametyped(valueroundtrip(:anyval, value)[1], value)
    end
    dict = savedict(RecoPlan(M4Values; real = 1 // 2))
    raw = dict["plan"]["real"]
    @test raw["num"] == 1
    @test raw["den"] == 2
    raw["den"] = 0
    err = caught(() -> loadtext(tomltext(dict)))
    @test err isa PlanError
    @test pathis(err, "real")
    # The value of a property declared `Union{Nothing, T}` set to `nothing` is set, not missing
    plan = RecoPlan(M4Values; opt = nothing)
    @test haskey(savedict(plan)["plan"], "opt")
    loaded = roundtrip(plan)
    @test isnothing(loaded.opt)
    @test !ismissing(loaded, :opt)
    # Structs of registered modules are built with the constructor taking the fields in order
    spec = savedict(RecoPlan(M4Values; spec = M4Spec(2, "s", [1.0])))["plan"]["spec"]
    @test spec["n"] == 2
    @test spec["name"] == "s"
    @test spec["weights"] == [1.0]
    # Values of a concrete declared type are written without their type
    @test savedict(RecoPlan(M4Values; vec = [1, 2]))["plan"]["vec"] == [1, 2]
    @test savedict(RecoPlan(M4Values; int = 3))["plan"]["int"] == 3
    @test savedict(RecoPlan(M4Values; str = "s"))["plan"]["str"] == "s"
    # A whole plan with all values
    algo = M4ParamAlgo(params = M4Values(int = 1, complex = 2im, color = m4blue, realtype = Float32, fn = m4_square,
      srange = 0.0:0.25:1.0, tup = (1, 2.0, "3"), nt = (a = 1, b = "2"), opt = nothing, matrix = ones(2, 3),
      spec = M4Spec(1, "1", [1.0]), real = Int32(2), anyval = :x, absvec = Float32[1]))
    loaded = roundtrip(toPlan(algo))
    @test deepeq(build(loaded).params, algo.params)
    @test savetext(loaded) == savetext(toPlan(algo))
  end

  @testset "Values that cannot be saved" begin
    function saveerror(name, value)
      plan = RecoPlan(M4ParamAlgo; params = RecoPlan(M4Values))
      setproperty!(plan.params, name, value)
      return caught(() -> savetext(plan))
    end
    offset = 1
    for (name, value) in Any[(:anyval, x -> x + offset), (:fn, x -> 2x), (:anyval, M4Other.M4Foreign(1)),
                            (:anyval, [x -> x])]
      @testset "$name = $(typeof(value))" begin
        err = saveerror(name, value)
        @test err isa ArgumentError
        @test occursin(string(name), errtext(err))
      end
    end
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
    # Inline tables as in the documented format
    @test occursin(r"_links\.numAverages\s*=\s*\{", text)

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
    info = only(filter(c -> c.name == :m4_operator, cacheinfo(loaded)))
    @test info.maxsize == 3
    @test TOML.parse(savetext(roundtrip(loaded)))["caches"]["m4_operator"] == 3
  end

  @testset "Custom lower and lift of the modality" begin
    plan = toPlan(M4ParamAlgo(params = M4Custom(angle = M4Deg(90.0), angles = [M4Deg(1.0), M4Deg(2.5)])))
    text = savetext(plan)
    dict = TOML.parse(text)
    @test dict["plan"]["params"]["angle"] == "90.0 deg"
    @test dict["plan"]["params"]["angles"] == ["1.0 deg", "2.5 deg"]
    loaded = loadtext(text)
    @test loaded.params.angle == M4Deg(90.0)
    @test loaded.params.angles == [M4Deg(1.0), M4Deg(2.5)]
    @test loaded.params.angles isa Vector{M4Deg}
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
      # A value of an abstract declared type with a foreign type
      text = savetext(RecoPlan(M4Values; anyval = M4Spec(1, "x", Float64[])))
      text = replace(text, m4name("M4Spec") => othername("M4Other", "M4Spec"))
      err = loaderror(text)
      @test err isa PlanError
      @test pathis(err, "anyval")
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
