# Types, modalities and helpers shared by modalities.jl and plan_files.jl

# The module whose types plans of the test modalities may contain
module M4Types
using AbstractImageReconstruction
const AIR = AbstractImageReconstruction

abstract type AbstractM4Algo <: AbstractImageReconstructionAlgorithm end
abstract type AbstractM4Params <: AbstractImageReconstructionParameters end
abstract type AbstractM4Solver <: AbstractM4Params end

@enum M4Color m4red m4green m4blue

# Saved with `lower`/`lift` of the modality as a table of its fields
struct M4Spec
  n::Int64
  name::String
  weights::Vector{Float64}
end

# Values of an abstract type, saved by the modality by their fields
abstract type AbstractM4Shape end
struct M4Circle <: AbstractM4Shape
  r::Float64
end
struct M4Square <: AbstractM4Shape
  a::Float64
end

# Saved by its fields, with fields of concrete struct, tuple and vector types
struct M4Frame
  circle::M4Circle
  size::Tuple{Int64, Int64}
  weights::Vector{Float64}
end

# Saved by a modality whose `lower` changes the type of `content`
struct M4Box
  content::Any
end

# A struct without `lower`/`lift` methods: cannot be saved
struct M4Plain
  x::Int64
end

# Saved with a `lower`/`lift` of the modality
struct M4Deg
  value::Float64
end

# A file-backed value, found by its id with a caller's style
struct M4File
  path::String
  id::String
end

# Named functions for links and values
m4_count(frames) = length(frames)
m4_sum(frames, iterations) = Float64(sum(frames) + iterations)
m4_square(x) = x^2

# Counts the computations of the cached call in `perform`
const M4_OPCALLS = Ref(0)
m4_operator(n) = (M4_OPCALLS[] += 1; n)

@parameter struct M4Pre <: AbstractM4Params
  frames::Vector{Int64} = Int64[]
  numAverages::Int64 = 1
end

@parameter struct M4SolverA <: AbstractM4Solver
  iterations::Int64 = 10
  reg::Float64 = 0.1
end

@parameter struct M4SolverB <: AbstractM4Solver
  iterations::Int64 = 5
end

# Not exported, in a submodule
module Inner
using AbstractImageReconstruction
using ..M4Types: AbstractM4Solver
@parameter struct M4SolverD <: AbstractM4Solver
  iterations::Int64 = 2
end
end

@parameter struct M4Steps <: AbstractM4Params
  steps::Vector{AbstractM4Params} = AbstractM4Params[]
  label::String = "steps"
end

@parameter struct M4Values <: AbstractM4Params
  int::Int64 = 0
  float::Float64 = 0.0
  float32::Float32 = 0.0f0
  bool::Bool = false
  str::String = ""
  sym::Symbol = :a
  color::M4Color = m4red
  realtype::Type{<:Real} = Float64
  anytype::Type = Int64
  fn::Function = identity
  tup::Tuple{Int64, Float64, String} = (0, 0.0, "")
  ntup::NTuple{3, Int64} = (0, 0, 0)
  nothingval::Nothing = nothing
  vec::Vector{Int64} = Int64[]
  fvec::Vector{Float64} = Float64[]
  syms::Vector{Symbol} = Symbol[]
  colors::Vector{M4Color} = M4Color[]
  tuples::Vector{Tuple{Int64, String}} = Tuple{Int64, String}[]
  nested::Vector{Vector{Int64}} = Vector{Int64}[]
  # Kinds without a default of AIR
  plain::M4Plain = M4Plain(0)
  complex::ComplexF64 = 0.0im
  range::UnitRange{Int64} = 1:1
  matrix::Matrix{Float64} = zeros(0, 0)
  real::Real = 0
  anyval::Any = nothing
  absvec::AbstractVector = Int64[]
end

@parameter struct M4Custom <: AbstractM4Params
  angle::M4Deg = M4Deg(0.0)
  angles::Vector{M4Deg} = M4Deg[]
  file::M4File = M4File("", "")
  frames::Vector{Int64} = Int64[]
  spec::M4Spec = M4Spec(0, "", Float64[])
  complex::ComplexF64 = 0.0im
  cvec::Vector{ComplexF32} = ComplexF32[]
  shape::AbstractM4Shape = M4Circle(1.0)
  shapes::Vector{AbstractM4Shape} = AbstractM4Shape[]
end

# Properties whose declared type does not determine the type of their value, and one that does
@parameter struct M4Tagged{W} <: AbstractM4Params
  window::W = :hann
  union::Union{Int64, String} = 0
  maybe::Union{Nothing, M4Circle} = nothing
  shape::AbstractM4Shape = M4Circle(1.0)
  any::Any = nothing
  real::Real = 0
  shapes::Vector{AbstractM4Shape} = AbstractM4Shape[]
  reals::Vector{Real} = Real[]
  pair::Tuple{AbstractM4Shape, Real} = (M4Circle(1.0), 0)
  circle::M4Circle = M4Circle(1.0)
  frame::M4Frame = M4Frame(M4Circle(1.0), (1, 1), Float64[])
  box::M4Box = M4Box(nothing)
end

@reconstruction struct M4Algo{S <: AbstractM4Solver} <: AbstractM4Algo
  pre::M4Pre
  solver::S
  scale::Float64 = 1.0
end
function AIR.perform(algo::M4Algo, x)
  n = @cached :shared maxsize=3 m4_operator(algo.pre.numAverages)
  return algo.scale * n * x
end

@reconstruction struct M4ParamAlgo{P <: AbstractM4Params} <: AbstractM4Algo
  params::P
  scale::Float64 = 1.0
end
AIR.perform(algo::M4ParamAlgo, x) = algo.scale * x

@reconstruction struct M4Two{A <: AbstractM4Algo, B <: AbstractM4Algo} <: AbstractM4Algo
  first::A
  second::B
end
AIR.perform(algo::M4Two, x) = reconstruct(algo.second, reconstruct(algo.first, x))
end # module M4Types

# Registered later with `addmodule!`
module M4Extra
using AbstractImageReconstruction
using ..M4Types: AbstractM4Solver
@parameter struct M4SolverC <: AbstractM4Solver
  iterations::Int64 = 3
end
end

# Never registered
module M4Other
struct M4Foreign
  x::Int64
end
end

using .M4Types
using .M4Types: AbstractM4Algo, AbstractM4Params, AbstractM4Solver, AbstractM4Shape, M4Circle, M4Square, M4Plain,
  M4Pre, M4SolverA, M4SolverB, M4Steps, M4Values, M4Custom, M4Tagged, M4Frame, M4Box, M4Algo, M4ParamAlgo, M4Two,
  M4Spec, M4Deg, M4File, M4Color, m4red, m4green, m4blue, m4_count, m4_sum, m4_square, M4_OPCALLS

# The modality of the M4Types algorithms, with a registry over a temporary folder
struct M4Mod <: AbstractModality end
const M4_DIR = mktempdir()
const M4_REGISTRY = AIR.PlanRegistry(paths = [M4_DIR], modules = [M4Types])
AIR.registry(::M4Mod) = M4_REGISTRY
AIR.modality(::Type{<:M4Types.AbstractM4Algo}) = M4Mod()

# Values of M4Types that the modality saves itself: a string, tables of fields and complex numbers as pairs
StructUtils.lower(::M4Mod, x::M4Deg) = "$(x.value) deg"
StructUtils.lift(::M4Mod, ::Type{M4Deg}, source::AbstractString) = (M4Deg(parse(Float64, first(split(source)))), source)
StructUtils.lower(::M4Mod, x::M4File) = Dict("path" => x.path, "id" => x.id)
StructUtils.lift(::M4Mod, ::Type{M4File}, source::AbstractDict) = (M4File(source["path"], source["id"]), source)
StructUtils.lower(::M4Mod, x::M4Spec) = Dict("n" => x.n, "name" => x.name, "weights" => x.weights)
StructUtils.lift(::M4Mod, ::Type{M4Spec}, source::AbstractDict) =
  (M4Spec(source["n"], source["name"], Float64.(source["weights"])), source)
StructUtils.lower(::M4Mod, x::Complex) = [Float64(real(x)), Float64(imag(x))]
StructUtils.lift(::M4Mod, ::Type{T}, source::AbstractVector) where {T <: Complex} = (T(source[1], source[2]), source)
# Structs by their fields with StructUtils; the lifted types are recorded
const M4_LIFTED = Type[]
StructUtils.lower(::M4Mod, x::Union{AbstractM4Shape, M4Frame}) = StructUtils.make(Dict{String, Any}, x)
function StructUtils.lift(::M4Mod, ::Type{T}, source::AbstractDict) where {T <: Union{AbstractM4Shape, M4Frame}}
  any(k -> startswith(k, "_"), keys(source)) && error("the modality received the keys $(collect(keys(source)))")
  push!(M4_LIFTED, T)
  return StructUtils.make(M4Mod(), T, source)
end

# A modality with three format versions for the migration tests
struct M4MigMod <: AbstractModality end
const M4_MIG_REGISTRY = AIR.PlanRegistry(paths = String[], modules = [M4Types])
AIR.registry(::M4MigMod) = M4_MIG_REGISTRY
AIR.formatversion(::M4MigMod) = 3
const M4_MIGRATIONS = Int[]

# A modality whose `lower` of `M4Box` writes its content as a string, for testplans
struct M4Lossy <: AbstractModality end
const M4_LOSSY_DIR = mktempdir()
const M4_LOSSY_REGISTRY = AIR.PlanRegistry(paths = [M4_LOSSY_DIR], modules = [M4Types])
AIR.registry(::M4Lossy) = M4_LOSSY_REGISTRY
StructUtils.lower(::M4Lossy, x::M4Box) = Dict("content" => string(x.content))
StructUtils.lift(::M4Lossy, ::Type{M4Box}, source::AbstractDict) = (M4Box(source["content"]), source)

# A modality with its own name in files
struct M4Named <: AbstractModality end
const M4_NAMED_REGISTRY = AIR.PlanRegistry(paths = String[], modules = [M4Types])
AIR.registry(::M4Named) = M4_NAMED_REGISTRY
AIR.modalityname(::M4Named) = "named-modality"

# A modality whose registry also holds Base, for functions of Base as values
struct M4BaseMod <: AbstractModality end
const M4_BASE_REGISTRY = AIR.PlanRegistry(paths = String[], modules = [M4Types])
AIR.registry(::M4BaseMod) = M4_BASE_REGISTRY

# A caller's style: finds files by their id
const M4_FILES = Dict("abc" => "/server/abc.sino")
struct M4Server <: AbstractPlanStyle
  modality::M4Mod
end
AIR.modality(style::M4Server) = style.modality
function StructUtils.lift(::M4Server, ::Type{T}, source::AbstractDict) where {T <: M4File}
  return (M4File(M4_FILES[source["id"]], source["id"]), source)
end

# A caller's style that writes files by their id only
struct M4Writer <: AbstractPlanStyle
  modality::M4Mod
end
AIR.modality(style::M4Writer) = style.modality
StructUtils.lower(::M4Writer, x::M4File) = Dict("path" => "", "id" => x.id)

# A caller's style whose `lower` writes a key of AbstractImageReconstruction
struct M4Underscore <: AbstractPlanStyle
  modality::M4Mod
end
AIR.modality(style::M4Underscore) = style.modality
StructUtils.lower(::M4Underscore, x::M4Circle) = Dict("_type" => "circle", "r" => x.r)

# Set by code that a plan file must not be able to run
const M4_EVALUATED = Ref(false)

# Helpers

# Equality of values with their types, field by field for structs (whose `==` compares array fields by identity)
function deepeq(a, b)
  typeof(a) == typeof(b) || return false
  a isa Union{Number, AbstractString, Symbol, Type, Function, Nothing, Enum} && return isequal(a, b)
  a isa AbstractImageReconstructionAlgorithm && return a == b
  a isa AbstractArray && return size(a) == size(b) && all(i -> deepeq(a[i], b[i]), eachindex(a, b))
  a isa Union{Tuple, NamedTuple} && return all(i -> deepeq(a[i], b[i]), 1:length(a))
  if isstructtype(typeof(a))
    return all(1:nfields(a)) do i
      isdefined(a, i) == isdefined(b, i) && (!isdefined(a, i) || deepeq(getfield(a, i), getfield(b, i)))
    end
  end
  return isequal(a, b)
end

function savetext(plan, style = M4Mod())
  io = IOBuffer()
  savePlan(io, plan, style)
  return String(take!(io))
end
loadtext(text::AbstractString, style = M4Mod()) = loadPlan(IOBuffer(text), style)
roundtrip(plan, style = M4Mod()) = loadtext(savetext(plan, style), style)
savedict(plan, style = M4Mod()) = TOML.parse(savetext(plan, style))
tomltext(dict) = sprint(TOML.print, dict)

m4_algo(; frames = [1, 2, 3], iterations = 4, scale = 2.0, solver = M4SolverA(iterations = iterations)) =
  M4Algo(pre = M4Pre(frames = frames, numAverages = 2), solver = solver, scale = scale)
m4_plan(; kwargs...) = toPlan(m4_algo(; kwargs...))

# The module path of M4Types as written in files ("M4Types" or "Main.M4Types"), taken from a saved file
const M4_PREFIX = Ref{String}("")
function m4prefix()
  if isempty(M4_PREFIX[])
    saved = savedict(m4_plan())["plan"]["pre"]["_type"]
    M4_PREFIX[] = String(first(rsplit(saved, '.'; limit = 2)))
  end
  return M4_PREFIX[]
end
# The name of a type or function of M4Types as written in files
m4name(name) = m4prefix() * "." * name
# The same for another module next to M4Types
othername(mod, name) = replace(m4prefix(), "M4Types" => mod) * "." * name

# Whether the path of a `PlanError` is `p` (from the root plan, or from the file's `plan` table)
pathis(err, p) = err isa PlanError &&
  (err.path == p || err.path == (isempty(p) ? "plan" : "plan." * p))

# The first `n` lines of a text without comments and surrounding spaces
headlines(text, n = 3) = [strip(first(split(l, '#'))) for l in first(split(text, '\n'), n)]

function setmtime(file, t)
  run(`touch -d @$(round(Int, t)) $file`)
  return file
end
