# Round trips of every kind of value that AbstractImageReconstruction writes with its own defaults: as a property of a
# concrete and of a non-concrete declared type, and as a field of a struct saved with the StructUtils pattern

module RTTypes
using AbstractImageReconstruction

abstract type AbstractRTParams <: AbstractImageReconstructionParameters end

@enum RTColor rtred rtgreen rtblue
rt_square(x) = x^2

# Every kind as a field of a concrete type, saved with `StructUtils.make` by the modality
struct RTFields
  int::Int64
  i32::Int32
  float::Float64
  f32::Float32
  str::String
  bool::Bool
  sym::Symbol
  color::RTColor
  none::Nothing
  maybe::Union{Nothing, Int64}
  vec::Vector{Int64}
  f32vec::Vector{Float32}
  syms::Vector{Symbol}
  tup::Tuple{Int64, Symbol, String}
  type::Type{<:Real}
  fn::Function
end

# A launch configuration whose work group size is optional
struct RTLaunch
  workgroupsize::Union{Nothing, Int}
  blocks::Int
end

# Every kind as a property of a concrete declared type
@parameter struct RTConcrete <: AbstractRTParams
  int::Int64 = 0
  i32::Int32 = 0
  float::Float64 = 0.0
  f32::Float32 = 0.0f0
  str::String = ""
  bool::Bool = false
  sym::Symbol = :a
  color::RTColor = rtred
  none::Nothing = nothing
  vec::Vector{Int64} = Int64[]
  f32vec::Vector{Float32} = Float32[]
  syms::Vector{Symbol} = Symbol[]
  tup::Tuple{Int64, Symbol, String} = (0, :a, "")
  type::DataType = Int64
  fn::typeof(rt_square) = rt_square
end

# Properties of non-concrete declared types: `Any`, a free type parameter, abstract types and a `Union`
@parameter struct RTOpen{W} <: AbstractRTParams
  any::Any = nothing
  window::W = nothing
  real::Real = 0
  maybe::Union{Nothing, Int64} = nothing
  text::AbstractString = ""
  type::Type = Int64
  fn::Function = rt_square
  vec::AbstractVector = Int64[]
  tup::Tuple = ()
  anys::Vector{Any} = Any[]
end

# Structs saved by their fields
@parameter struct RTHolder <: AbstractRTParams
  fields::RTFields = RTFields(0, 0, 0.0, 0.0f0, "", false, :a, rtred, nothing, nothing, Int64[], Float32[], Symbol[],
    (0, :a, ""), Int64, rt_square)
  launch::RTLaunch = RTLaunch(nothing, 1)
  launches::Vector{RTLaunch} = RTLaunch[]
  any::Any = nothing
end
end # module RTTypes

using .RTTypes: RTConcrete, RTOpen, RTHolder, RTFields, RTLaunch, RTColor, rtred, rtgreen, rtblue, rt_square

struct RTMod <: AbstractModality end
const RT_REGISTRY = AIR.PlanRegistry(paths = String[], modules = [RTTypes])
AIR.registry(::RTMod) = RT_REGISTRY

# The StructUtils pattern of the modality packages; `lift` must not see keys of AIR
const RT_LIFTED = Type[]
StructUtils.lower(::RTMod, x::Union{RTFields, RTLaunch}) = StructUtils.make(Dict{String, Any}, x)
function StructUtils.lift(::RTMod, ::Type{T}, source::AbstractDict) where {T <: Union{RTFields, RTLaunch}}
  any(k -> startswith(k, "_"), keys(source)) && error("the modality received the keys $(collect(keys(source)))")
  push!(RT_LIFTED, T)
  return StructUtils.make(RTMod(), T, source)
end

# Whether `x`, plain data of a file, holds a type tag of AIR at any depth
hastag(x) = x isa AbstractDict ? (haskey(x, "_type") || any(hastag, values(x))) :
            x isa AbstractVector ? any(hastag, x) : false
istagged(x, name) = x isa AbstractDict && keys(x) == Set(["_type", "_value"]) && x["_type"] == name

# Value of the property `name` after a round trip, its plain data in the file, and the loaded plan
function rtproperty(T, name::Symbol, value)
  plan = RecoPlan(T)
  setproperty!(plan, name, value)
  saved = savedict(plan, RTMod())["plan"][string(name)]
  loaded = roundtrip(plan, RTMod())
  return getproperty(loaded, name), saved, loaded
end

# Whether `s` is the name of `name` of RTTypes as written in files
isrtname(s, name) = s isa String && endswith(s, "RTTypes." * name)

const RT_FIELDS = RTFields(-3, Int32(7), 2.5, 1.5f0, "a \"b\"\nλ", true, :sym, rtgreen, nothing, 4, [1, 2],
  Float32[0.5, 1.5], [:x, :y], (1, :t, "u"), Float32, rt_square)

@testset "Round trips of AIR's defaults" begin
  @testset "Concrete declared types: no tags" begin
    cases = Any[(:int, 42), (:i32, Int32(-4)), (:float, -2.5), (:f32, 1.5f0), (:str, "text with \"quotes\"\n"),
                (:bool, true), (:sym, :symbol), (:color, rtblue), (:none, nothing), (:vec, Int64[]), (:vec, [4, 5]),
                (:f32vec, Float32[1.5, 2.5]), (:syms, [:a, :b]), (:tup, (3, :s, "x")), (:type, Float32),
                (:type, RTConcrete), (:fn, rt_square)]
    for (name, value) in cases
      @testset "$name = $(repr(value))" begin
        loaded, saved, _ = rtproperty(RTConcrete, name, value)
        @test deepeq(loaded, value)
        @test !hastag(saved)
      end
    end
    # Plain data as written
    plan = RecoPlan(RTConcrete; i32 = Int32(3), f32 = 0.5f0, sym = :x, color = rtgreen, none = nothing,
      f32vec = Float32[1], tup = (1, :s, "t"), type = Float32, fn = rt_square)
    d = savedict(plan, RTMod())["plan"]
    @test d["i32"] === Int64(3)
    @test d["f32"] === 0.5
    @test d["sym"] == "x"
    @test d["color"] == "rtgreen"
    @test d["none"] == Dict()
    @test d["f32vec"] == [1.0]
    @test d["tup"] == [1, "s", "t"]
    @test d["type"] == "Float32"
    @test isrtname(d["fn"], "rt_square")
    loaded = roundtrip(plan, RTMod())
    @test deepeq(build(loaded), build(plan))
    @test savetext(loaded, RTMod()) == savetext(plan, RTMod())
  end

  # (name, value, tag): the expected type tag, `nothing` for none, `missing` where the rule says nothing about it
  opencases = Any[
    # Values whose plain data loads as their type: no tag
    (:any, 42, nothing), (:any, -2.5, nothing), (:any, "abc", nothing), (:any, true, nothing),
    (:real, 42, nothing), (:real, -2.5, nothing), (:real, false, nothing),
    (:maybe, 3, nothing), (:text, "abc", nothing),
    # Other numbers, symbols and enums keep their tag
    (:any, Int32(5), "Int32"), (:any, 1.5f0, "Float32"), (:any, :sym, "Symbol"),
    (:real, Int32(5), "Int32"), (:real, 1.5f0, "Float32"),
    (:any, rtgreen, missing),
    # `nothing`
    (:any, nothing, missing), (:maybe, nothing, missing),
    # Vectors and tuples
    (:any, [1, 2], missing), (:any, Float32[1, 2], missing), (:any, (1, "a"), missing),
    (:vec, [1, 2], missing), (:vec, Float32[1.5], missing), (:vec, [:a, :b], missing),
    (:tup, (1, "a", 2.5, true), missing), (:tup, (Int32(1), :a, rtblue), missing),
    # Types and functions by name, never with a tag
    (:any, Union{Int64, String}[1, "a"], missing),
    (:any, Float32, nothing), (:any, RTConcrete, nothing), (:any, Vector{Int64}, nothing), (:any, rt_square, nothing),
    (:type, Float32, nothing), (:type, RTConcrete, nothing), (:type, Vector{Int64}, nothing),
    # Named tuples and unit ranges
    (:any, (a = 1, b = Int32(2)), missing), (:any, 3:7, missing),
    # Tuples as type parameters, such as the names of a named tuple
    (:type, NamedTuple{(:a, :b), Tuple{Int64, Bool}}, nothing), (:type, NamedTuple{(:a,), Tuple{Int64}}, nothing),
    (:fn, rt_square, nothing),
  ]
  @testset "Non-concrete declared types" begin
    for (name, value, tag) in opencases
      @testset "$name = $(repr(value))" begin
        loaded, saved, _ = rtproperty(RTOpen, name, value)
        @test deepeq(loaded, value)
        if isnothing(tag)
          @test !hastag(saved)
        elseif !ismissing(tag)
          @test istagged(saved, tag)
        end
      end
    end
    # Types and functions are written as their names
    _, saved, _ = rtproperty(RTOpen, :any, rt_square)
    @test isrtname(saved, "rt_square")
    _, saved, _ = rtproperty(RTOpen, :any, Float32)
    @test saved == "Float32"
  end

  @testset "Elements of vectors and tuples" begin
    plain = Any[1, -2.5, "a", true]
    loaded, saved, _ = rtproperty(RTOpen, :anys, plain)
    @test deepeq(loaded, plain)
    @test saved == plain
    @test !hastag(saved)
    loaded, saved, _ = rtproperty(RTOpen, :anys, Any[Float32, rt_square])
    @test deepeq(loaded, Any[Float32, rt_square])
    @test !hastag(saved)
    tagged = Any[:a, Int32(1), 1.5f0, rtred, nothing]
    loaded, saved, _ = rtproperty(RTOpen, :anys, tagged)
    @test deepeq(loaded, tagged)
    @test istagged(saved[1], "Symbol")
    @test istagged(saved[2], "Int32")
    @test istagged(saved[3], "Float32")
    # Tuples in an abstract tuple type: the elements of plain types without tags
    _, saved, _ = rtproperty(RTOpen, :tup, (1, "a"))
    @test saved == [1, "a"]
  end

  @testset "Strings that look like names stay strings" begin
    for value in ("Float32", "Int64", "rt_square", "RTTypes.rt_square", "RTTypes.RTConcrete")
      for name in (:any, :window, :text)
        loaded, saved, _ = rtproperty(RTOpen, name, value)
        @test deepeq(loaded, value)
        # Strings that name a type or function keep their tag where the declared type admits these
        name === :text || value == "rt_square" || @test istagged(saved, "String")
      end
    end
  end

  @testset "Free type parameters" begin
    for value in (:hann, "hann", 42, 2.5, Int32(2), true, nothing, rtblue, Float32, RTConcrete, rt_square, [1, 2],
                  (1, :a), RTLaunch(nothing, 2))
      @testset "window = $(repr(value))" begin
        loaded, saved, plan = rtproperty(RTOpen, :window, value)
        @test deepeq(loaded, value)
        @test build(plan) isa RTOpen{typeof(value)}
        value isa Union{Int64, Float64, String, Bool, Type, Function} && @test !hastag(saved)
      end
    end
    # The CTReco case: a named function as the window
    _, saved, plan = rtproperty(RTOpen, :window, rt_square)
    @test isrtname(saved, "rt_square")
    @test build(plan).window === rt_square
  end

  @testset "Names checked against the declared type" begin
    base = savedict(RecoPlan(RTOpen; text = "x"), RTMod())
    fn = savedict(RecoPlan(RTOpen; fn = rt_square), RTMod())["plan"]["fn"]
    for (name, raw) in (("type", fn), ("fn", "Float32"), ("fn", "RTTypes.RTConcrete"))
      d = deepcopy(base)
      d["plan"][name] = raw
      err = caught(() -> loadtext(tomltext(d), RTMod()))
      @test err isa PlanError
      @test pathis(err, name)
    end
    base = savedict(RecoPlan(RTConcrete; int = 1), RTMod())
    for (name, raw) in (("type", fn), ("fn", "Float32"), ("fn", replace(fn, "rt_square" => "nosuchfunction")))
      d = deepcopy(base)
      d["plan"][name] = raw
      err = caught(() -> loadtext(tomltext(d), RTMod()))
      @test err isa PlanError
      @test pathis(err, name)
    end
  end

  @testset "Fields of a struct saved with StructUtils" begin
    empty!(RT_LIFTED)
    loaded, saved, _ = rtproperty(RTHolder, :fields, RT_FIELDS)
    @test deepeq(loaded, RT_FIELDS)
    @test !hastag(saved)
    @test saved["i32"] === Int64(7)
    @test saved["sym"] == "sym"
    @test saved["color"] == "rtgreen"
    @test saved["none"] == Dict()
    @test saved["maybe"] == 4
    @test saved["type"] == "Float32"
    @test isrtname(saved["fn"], "rt_square")
    @test RT_LIFTED == [RTFields]
    # `nothing` in a field of type `Union{Nothing, Int64}`
    value = RTFields(ntuple(i -> getfield(RT_FIELDS, i), 9)..., nothing, ntuple(i -> getfield(RT_FIELDS, 10 + i), 6)...)
    loaded, saved, _ = rtproperty(RTHolder, :fields, value)
    @test deepeq(loaded, value)
    @test saved["maybe"] == Dict()
    # The launch configuration with and without a work group size
    for launch in (RTLaunch(nothing, 4), RTLaunch(64, 4))
      loaded, saved, _ = rtproperty(RTHolder, :launch, launch)
      @test deepeq(loaded, launch)
      @test !hastag(saved)
    end
    # Vectors of structs, and a struct in a property of type `Any` with the tag of its type
    launches = [RTLaunch(nothing, 1), RTLaunch(32, 2)]
    loaded, saved, _ = rtproperty(RTHolder, :launches, launches)
    @test deepeq(loaded, launches)
    @test !hastag(saved)
    loaded, saved, _ = rtproperty(RTHolder, :any, RT_FIELDS)
    @test deepeq(loaded, RT_FIELDS)
    @test saved isa AbstractDict && isrtname(saved["_type"], "RTFields")
    # A whole plan, saved again unchanged
    plan = RecoPlan(RTHolder; fields = RT_FIELDS, launch = RTLaunch(nothing, 3), launches = launches)
    loaded = roundtrip(plan, RTMod())
    @test deepeq(build(loaded), build(plan))
    @test savetext(loaded, RTMod()) == savetext(plan, RTMod())
  end
end
