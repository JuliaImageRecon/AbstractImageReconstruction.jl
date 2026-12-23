include("../../literate/example/example_include_all.jl") #hide

# # Saving and Loading Plans
# A `RecoPlan` is saved as a TOML file and loaded again. The file holds the structure of the algorithm and the values
# of its properties, not the binary representation of the algorithm. A plan loaded from a file is built with the
# keyword constructors of the package, so the file stays usable as long as the keywords do. Plans are saved for a
# modality, here the modality `Radon` of the example package (see the interface of the example): the modality
# names the file and holds the modules whose types the file may contain.

# ## Saving and loading a plan
# We save a direct reconstruction of the example. `savePlan` takes a file name or an `IO`, the plan and the modality;
# without the modality it uses that of the algorithm:
pre = RadonPreprocessingParameters(frames = collect(1:3))
reco = RadonFilteredBackprojectionParameters(; angles = angles[1:4], shape, window = :hann)
plan = toPlan(DirectRadonAlgorithm(; pre, reco))
savePlan(stdout, plan, Radon())

# The header gives the modality and the syntax version of AbstractImageReconstruction. It also gives the version of the
# modality (`version = "1.2.0"`), by default that of its package. A package defines
# `AbstractImageReconstruction.planversion(::Radon) = v"0.2"` to count only the changes of its parameters. The example
# package of these pages is a module without a package, so its files have none. Each plan is a table with its type under
# `_type`, written with the module path from a module of the registry of the modality. Properties that are missing are
# not written, so a plan cleared with `clear!` is a template:
clear!(plan)
savePlan(stdout, plan, Radon())

# A package can prepare such templates for its users. Keywords of `setAll!` and `reconstruct` reach the properties of
# all parameters that are plans in the template. A parameter that is only the default of its property is not part of
# the plan, and its properties are not found. So set a `RecoPlan` of every parameter whose properties users should reach
# by keyword, also if it is the default.

# `loadPlan` takes the file and the modality. Types are looked up in the registered modules and their submodules and
# in Julia's `Base`, functions in the registered modules only. No code is loaded from a file, and loading calls no
# function or constructor of other modules:
io = IOBuffer()
savePlan(io, toPlan(DirectRadonAlgorithm(; pre, reco)), Radon())
seekstart(io)
loaded = loadPlan(io, Radon())
#-
loaded.reco.angles == reco.angles

# ## Writing values
# Each value is written with `StructUtils.lower` and read with `StructUtils.lift`, with the modality as the
# StructUtils style. AbstractImageReconstruction defines these methods for booleans, integers, floats and strings,
# symbols and enums, `nothing`, vectors and tuples, and types and functions with a name in the registered modules.
# Parameters and algorithms are plans. Values of all other types are written by methods that the package of the
# modality defines for its value types. `lower` returns plain data, a `Dict{String, Any}`, a vector, a string, a
# boolean, an integer or a float, nested, and `lift` receives the same. Only `savePlan` and `loadPlan` write and parse
# the file, so the methods do not depend on its format.

# A value is read as the declared type of its property. If that type does not determine the concrete type of the
# value, as for a `Union`, an abstract type, `Any` or a free type parameter, AbstractImageReconstruction saves the
# type with the value, as a table of `_type` and `_value`, and calls `lift` with that type; elements of vectors and
# tuples likewise with their declared element type. Values whose plain data is read as their type anyway are written
# without it: types and functions by their name, and `Int64`, `Float64`, `Bool` and `String` values, except a string
# that names a type or function of the declared type. Keys that start with `_` belong to
# AbstractImageReconstruction: `lower` and `lift` see the value only. The example package saves the regularization
# terms of the iterative reconstruction, structs of RegularizedLeastSquares, with its own methods (see the iterative
# reconstruction of the example). The vector `reg` has an abstract element type, so each term is saved with its type:
plan = RecoPlan(IterativeRadonReconstructionParameters; solver = CGNR, iterations = 10,
  reg = [L2Regularization(0.001), PositiveRegularization()], shape)
savePlan(stdout, plan, Radon())

# A value without a method, such as an operator, a closure or an array on a GPU, is an `ArgumentError` that names the
# property. Here a closure is the value of a parameter of this page, whose module we add to the registry:
@parameter struct ScaleParameters <: AbstractRadonParameters
  scale::Function
end
addmodule!(Radon(), @__MODULE__)
try
  savePlan(stdout, RecoPlan(ScaleParameters; scale = x -> 2x), Radon())
catch err
  showerror(stdout, err)
end

# ## Saving links
# A link is saved in the table `_links` of its plan, with the name of its function and the paths of its sources
# relative to the plan of the property, with `^` for the parent. A derived property is saved as its link only, a set
# one with its value and its link:
plan = RecoPlan(DirectRadonAlgorithm; pre = RecoPlan(RadonPreprocessingParameters; frames = collect(1:3)),
  reco = RecoPlan(RadonBackprojectionParameters))
link!(framecount, plan.pre, :numAverages, plan.pre, :frames)
savePlan(stdout, plan, Radon())

# The function of a link must be a function with a name in a registered module, here `framecount` of the example
# package. Functions of other modules, also those of Julia's `Base` such as `length`, are not saved and not loaded:
# loading a plan computes its links, so a file may only call functions of the registered modules. A modality that
# registers `Base` itself with `addmodule!` lets its files call any function of `Base`. A link with an anonymous
# function cannot be saved either:
link!(frames -> length(frames), plan.pre, :numAverages, plan.pre, :frames)
try
  savePlan(stdout, plan, Radon())
catch err
  showerror(stdout, err)
end

# The sizes of the caches of the plan store set with `cachesize!` (see the how-to on caching) are saved in the table
# `caches` and set again when the plan is loaded.

# ## Writing values of other types
# Values of other types are written with methods of `StructUtils.lower` and `StructUtils.lift` for the modality. As an
# example, we add a back projection with a geometry of [CTOperators.jl](https://github.com/JuliaImageRecon/CTOperators.jl),
# in a module of its own:
module GeometryReco
using AbstractImageReconstruction, CTOperators
using ..OurRadonReco
export CustomGeomBackprojectionParameters
@parameter struct CustomGeomBackprojectionParameters{G <: AbstractProjectionGeometry} <: AbstractDirectRadonReconstructionParameters
  n::Int64
  geometry::G
end
function (params::CustomGeomBackprojectionParameters)(::Type{<:AbstractDirectRadonAlgorithm}, data::AbstractArray{T, 3}) where {T}
  image = GridGeometry((params.n, params.n, params.geometry.nv); center = (0, 0, 0))
  return adjoint(JosephProjector(image, params.geometry)) * data
end
end
using .GeometryReco

# Plans may contain its types once the module is added to the registry of the modality. The type parameter `G` of the
# geometry does not determine its type, so the type is saved with the value, and its module CTOperators is added too:
addmodule!(Radon(), GeometryReco)
addmodule!(Radon(), CTOperators)
reco = RecoPlan(CustomGeomBackprojectionParameters; n = shape[1],
  geometry = parallel_beam(; angles = angles[1:4], nu = size(sinograms, 1), nv = shape[3], du = 1.0))
try
  savePlan(stdout, reco, Radon())
catch err
  showerror(stdout, err)
end

# The modality has no method for the geometry yet. A geometry made by `parallel_beam` is described by its angles and
# the number and size of the detector cells. We save these with a `lower` method for the modality:
using AbstractImageReconstruction.StructUtils, LinearAlgebra
function StructUtils.lower(::Radon, value::ParallelBeam)
  return Dict(
    "angles" => [atan(-value.direction[1, k], value.direction[2, k]) for k in 1:size(value.direction, 2)],
    "nu" => value.nu, "nv" => value.nv, "du" => norm(value.u[:, 1]), "dv" => norm(value.v[:, 1]))
end
savePlan(stdout, reco, Radon())

# `lift` gets the type saved with the value, here a `ParallelBeam` with its parameters, and the dictionary of `lower`,
# and returns the value and a state, as StructUtils expects:
function StructUtils.lift(::Radon, ::Type{<:ParallelBeam}, source::AbstractDict)
  geometry = parallel_beam(; angles = Float64.(source["angles"]), nu = source["nu"], nv = source["nv"],
    du = source["du"], dv = source["dv"])
  return geometry, source
end
io = IOBuffer()
savePlan(io, reco, Radon())
seekstart(io)
loaded = loadPlan(io, Radon())
loaded.geometry.direction ≈ reco.geometry.direction && loaded.geometry.u ≈ reco.geometry.u

# The methods hold only for geometries without detector offsets, which is enough for our example.

# ## Checking files
# Loading checks the file strictly. Errors are `PlanError`s with the path of the property: an unknown property, an
# unknown type or a type outside of the registered modules, a value of the wrong type or without the type that its
# property needs, a file of another modality, a syntax newer than that of AbstractImageReconstruction, and a missing
# header. For example, a misspelled property:
text = """
modality = "Radon"
syntax = 1

[plan]
_type = "OurRadonReco.RadonPreprocessingParameters"
numAverage = 2
"""
try
  loadPlan(IOBuffer(text), Radon())
catch err
  showerror(stdout, err)
end

# Files without the header are rejected:
try
  loadPlan(IOBuffer("[plan]\n_type = \"OurRadonReco.RadonPreprocessingParameters\"\n"), Radon())
catch err
  showerror(stdout, err)
end

# ## Using a caller's style
# A caller of a package, such as a reconstruction server, may need to save or load some values differently. It defines
# its own style, a subtype of `AbstractPlanStyle` with a modality. `lower` and `lift` methods that the style does not
# define fall back to those of the modality, then to those of AbstractImageReconstruction. The header and the hooks
# that recover older plans come from the modality, so the files are the same with either style.

# As an example, a preprocessing step reads sinograms from a file, which is saved by its path and an id of its
# content:
module SinogramFiles
using AbstractImageReconstruction
using ..OurRadonReco
export SinogramFile, SinogramFileParameters
struct SinogramFile
  path::String
  id::String
end
@parameter struct SinogramFileParameters <: AbstractRadonPreprocessingParameters
  file::SinogramFile
  frames::Vector{Int64} = Int64[]
end
end
using .SinogramFiles
addmodule!(Radon(), SinogramFiles)

# The modality saves the file with its path and id. Its fields describe it, so StructUtils converts it to a dictionary
# of its fields and back, also for fields that are structs themselves. `lift` reads back every field value that
# AbstractImageReconstruction writes by itself, such as `nothing`, numbers, strings, types and named functions, also in
# fields of a `Union` or abstract type:
StructUtils.lower(::Radon, file::SinogramFile) = StructUtils.make(Dict{String, Any}, file)
StructUtils.lift(::Radon, ::Type{T}, source::AbstractDict) where {T <: SinogramFile} =
  StructUtils.make(Radon(), T, source)
plan = RecoPlan(SinogramFileParameters; file = SinogramFile("/data/scan_1.h5", "c0ffee"))
savePlan(stdout, plan, Radon())

# `StructUtils.make` calls the type it gets, with its type parameters, with the values of the fields. A type whose
# constructors do not fit this, or that needs any other handling, gets its own `lift` method of the modality for
# `Type{<:ThatType}`. The example package does so for `L2Regularization` of RegularizedLeastSquares, which only has a
# constructor without type parameters:
StructUtils.lift(::Radon, ::Type{<:L2Regularization}, source::AbstractDict) = L2Regularization(source["λ"]), source

# A server keeps its files elsewhere and finds them by their id. Its style lifts the file from the id:
struct ServerStyle <: AbstractPlanStyle
  modality::Radon
  files::Dict{String, String}
end
AbstractImageReconstruction.modality(style::ServerStyle) = style.modality
function StructUtils.lift(style::ServerStyle, ::Type{SinogramFile}, source::AbstractDict)
  return SinogramFile(style.files[source["id"]], source["id"]), source
end
server = ServerStyle(Radon(), Dict("c0ffee" => "/srv/sinograms/c0ffee.h5"))
io = IOBuffer()
savePlan(io, plan, server)
seekstart(io)
loadPlan(io, server).file

# The same file loads with the modality alone, with the path as saved:
seekstart(io)
loadPlan(io, Radon()).file

# ## Loading plans of older versions
# Later versions of a package rename or remove types and properties. The version in the header never stops loading: a
# plan of any version, older or newer than the installed one, is loaded as it is, which works for most plans, since they
# set few properties. Only for a type or property that does not exist does loading call two hooks of the modality,
# which get the version of the modality from the header of the file (`nothing` if it has none) and the data as plain
# data, without the keys of AbstractImageReconstruction. Nested plans and values saved with their type are
# `SavedPlan`s and `SavedValue`s, with their type names as written in the file; a hook may move, copy or build them,
# and they keep their types wherever it puts them:
#
# - `recovertype(m, name, properties, version)` for a type that does not resolve, of a plan or of a value saved with
#   its type, with `name` as written in the file, with its module path. It returns `NewType => properties2`, a value
#   (for a value saved with its type) or `nothing`.
# - `recoverproperty(m, T, name, data, version)` for a property that the plan type `T` does not have. It returns
#   `newname => data2` to rename the property, `missing` to leave it out, or `nothing`.
#
# The defaults return `nothing`, so files stay checked strictly. Say version 0.5 of the example package had a parameter
# `RadonFramesParameters` with the properties `averages` and `comment`, and the installed version has
# `RadonPreprocessingParameters` with `numAverages` and without a comment:
const AIR = AbstractImageReconstruction
function AIR.recovertype(::Radon, name::String, properties, version)
  name == "OurRadonReco.RadonFramesParameters" || return nothing
  return RadonPreprocessingParameters => properties
end
function AIR.recoverproperty(::Radon, ::Type{<:RadonPreprocessingParameters}, name::String, data, version)
  name == "averages" && return "numAverages" => data
  name == "comment" && return missing
  return nothing
end
text = """
modality = "Radon"
syntax = 1
version = "0.5.0"

[plan]
_type = "OurRadonReco.RadonFramesParameters"
averages = 2
comment = "first scan"
"""
loadPlan(IOBuffer(text), Radon())

# The type is recovered first, then the properties of the new type; nested plans are recovered in the same way, and
# one warning lists what the hooks changed. Links of a recovered plan are kept if their sources still exist; links
# whose sources no longer exist are dropped and listed in the warning. A property renamed within a recovered type is
# renamed in `recovertype` or by `recoverproperty` for the new type. Values
# that only changed their shape need no hook: the `lift` method of the modality sees their plain data.
