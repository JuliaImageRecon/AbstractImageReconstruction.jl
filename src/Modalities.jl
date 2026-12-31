export AbstractPlanStyle, AbstractModality, PlanRegistry, addplans!, addmodule!, RecoPlans
@compat public modality, registry, modalityname, planversion, recovertype, recoverproperty

"""
    AbstractPlanStyle <: StructUtils.StructStyle

Abstract type of the styles with which plans are saved and loaded, see [`savePlan`](@ref) and [`loadPlan`](@ref). Every
[`AbstractModality`](@ref) is a style. A caller defines its own style to change how some values are saved or loaded,
for example to find data files on a server:

```julia
struct ServerStyle <: AbstractPlanStyle
  modality::Radon
end
AbstractImageReconstruction.modality(style::ServerStyle) = style.modality
StructUtils.lift(style::ServerStyle, ::Type{T}, source::AbstractDict) where {T <: RadonDataFile} = ...
```

`StructUtils.lower` and `StructUtils.lift` methods that the style does not define fall back to those of its modality,
then to those of AbstractImageReconstruction. The header of the file and the hooks
[`recovertype`](@ref AbstractImageReconstruction.recovertype) and
[`recoverproperty`](@ref AbstractImageReconstruction.recoverproperty) come from the modality, so a file is the same
with either style.
"""
abstract type AbstractPlanStyle <: StructUtils.StructStyle end

"""
    AbstractModality <: AbstractPlanStyle

Abstract type of imaging modalities. A package defines a subtype and returns an instance of it from
[`modality`](@ref AbstractImageReconstruction.modality) for its algorithms:

```julia
struct Radon <: AbstractModality end
const PLANS = PlanRegistry(paths = [joinpath(@__DIR__, "..", "plans")], modules = [OurRadonReco])
AbstractImageReconstruction.registry(::Radon) = PLANS
AbstractImageReconstruction.modality(::Type{<:AbstractRadonAlgorithm}) = Radon()
```

The modality selects the methods of [`cachekey`](@ref AbstractImageReconstruction.cachekey) that apply in a run, holds
the [`PlanRegistry`](@ref) with the plan files and modules of the modality, and is the style with which plans are saved
and loaded (see [`AbstractPlanStyle`](@ref)): packages define `StructUtils.lower(::Radon, x::T)` and
`StructUtils.lift(::Radon, ::Type{<:T}, source)` for their value types.
"""
abstract type AbstractModality <: AbstractPlanStyle end

"""
    modality(::Type{<:AbstractImageReconstructionAlgorithm})
    modality(style::AbstractPlanStyle)

Return the modality of an algorithm type, an [`AbstractModality`](@ref) or `nothing` (the default). Packages define it
on their abstract algorithm type:

```julia
struct MyModality <: AbstractModality end
AbstractImageReconstruction.modality(::Type{<:AbstractMyAlgorithm}) = MyModality()
```

The modality of a style is the style itself for a modality. A caller's [`AbstractPlanStyle`](@ref) defines this method
to return its modality.
"""
modality(::Type{<:AbstractImageReconstructionAlgorithm}) = nothing
modality(m::AbstractModality) = m
modality(style::AbstractPlanStyle) =
  throw(ArgumentError("style $(typeof(style)) has no modality; define " *
                      "`AbstractImageReconstruction.modality(::$(typeof(style)))`"))

"""
    modalityname(m::AbstractModality)

Return the name of the modality written to plan files, by default the name of its type: `string(nameof(typeof(m)))`.
A plan file of another name is not loaded with `m`.
"""
modalityname(m::AbstractModality) = string(nameof(typeof(m)))

"""
    planversion(m::AbstractModality)

Return the version of the parameters of the modality, a `VersionNumber` written to plan files, or `nothing` to write
none. By default, it is the version of the package that defines the type of `m`. A package defines its own to count
only the changes of its parameters:

```julia
AbstractImageReconstruction.planversion(::Radon) = v"0.2"
```

Defined for an abstract modality, the version also holds for the modalities of other packages below it, as do the
hooks [`recovertype`](@ref AbstractImageReconstruction.recovertype) and
[`recoverproperty`](@ref AbstractImageReconstruction.recoverproperty), which compare with it.
"""
planversion(m::AbstractModality) = pkgversion(parentmodule(typeof(m)))

"""
    recovertype(m::AbstractModality, name::String, properties, version)

Recover a plan or a value of the type `name` that does not resolve in the registered modules of `m`, such as a type
that a later version of the modality removed. `name` is the type name as written in the file, with its
module path, such as `"OurRadonReco.RadonFramesParameters"`. [`loadPlan`](@ref) calls it for the type of a plan and
for the type saved with a value. `properties` are the properties of the plan as a `Dict{String, Any}`, or the value,
as plain data without keys of AbstractImageReconstruction; nested plans are
[`SavedPlan`](@ref AbstractImageReconstruction.SavedPlan)s and nested values saved with their type
[`SavedValue`](@ref AbstractImageReconstruction.SavedValue)s, which keep their types wherever the hook puts them.
`version` is the [`planversion`](@ref AbstractImageReconstruction.planversion) of the modality that saved the file, or
`nothing` if the file has none; it is there for the decisions of the hook only, since loading never depends on the
version. Return

- `NewType => properties2`: the plan or value is loaded as `NewType` from the plain data `properties2`, as strictly as
  any other; nested plans and values of types that do not resolve are recovered in the same way;
- a value, for a value saved with its type;
- `nothing` (the default) for the usual [`PlanError`](@ref).

Other data is read by the declared types of `NewType`. A property renamed within a recovered type is renamed either
here, in `properties2`, or by [`recoverproperty`](@ref AbstractImageReconstruction.recoverproperty) for `NewType`.
Links of a recovered plan are kept if their sources still exist; links whose sources no longer exist are dropped. One
warning lists what the hooks changed while loading a file, the dropped links included.

```julia
function AbstractImageReconstruction.recovertype(::Radon, name::String, properties, version)
  name == "OurRadonReco.RadonFramesParameters" || return nothing
  properties["numAverages"] = pop!(properties, "averages")
  return RadonPreprocessingParameters => properties
end
```
"""
recovertype(::AbstractModality, name, properties, version) = nothing

"""
    recoverproperty(m::AbstractModality, T::Type, name::String, data, version)

Recover the property `name` of a plan of type `T`, which `T` does not have, such as a property that a later version of
the package of the modality renamed or removed. [`loadPlan`](@ref) calls it with the value of the property as plain
data `data` (with [`SavedPlan`](@ref AbstractImageReconstruction.SavedPlan)s and
[`SavedValue`](@ref AbstractImageReconstruction.SavedValue)s as for `recovertype`) and the `version` as for
[`recovertype`](@ref AbstractImageReconstruction.recovertype). Return
`newname => data2` to read `data2` as the property `newname`, `missing` to leave the property out, or `nothing` (the
default) for the usual [`PlanError`](@ref). The link of the property moves with it or is left out with it.

```julia
function AbstractImageReconstruction.recoverproperty(::Radon, ::Type{<:RadonPreprocessingParameters},
    name::String, data, version)
  name == "averages" && return "numAverages" => data
  name == "comment" && return missing
  return nothing
end
```
"""
recoverproperty(::AbstractModality, T, name, data, version) = nothing

"""
    PlanRegistry(; paths = String[], modules = Module[], maxplans = 3)

Plan files and modules of a modality. `paths` are folders with plan files (`.toml`), searched in order; the name of a
plan is its file name without `.toml`. `modules` are the modules whose types and functions plans may contain, with
their submodules. The types of Julia's `Base` and `Core` are always available, their functions are not: a file names
functions for links and for function values, which are called when a plan is loaded or built, so it may only name
functions of the registered modules. Registering `Base` lets files call any of its functions.

A package keeps the registry of its modality in a constant and returns it from
[`registry`](@ref AbstractImageReconstruction.registry):

```julia
const PLANS = PlanRegistry(paths = [joinpath(@__DIR__, "..", "plans")],
  modules = [OurRadonReco, RegularizedLeastSquares])
AbstractImageReconstruction.registry(::Radon) = PLANS
```

Other packages add their plans and modules in their `__init__` with [`addplans!`](@ref) and [`addmodule!`](@ref). The
registry also keeps the `maxplans` most recently used plans of `reconstruct(m, name, data)` with their cached results, see
[`reconstruct`](@ref); [`cachesize!`](@ref cachesize!(::AbstractPlanStyle, ::Integer)) changes this number.
"""
struct PlanRegistry
  paths::Vector{String}
  modules::Vector{Module}
  # Plans loaded by `reconstruct(m, name, ...)`: (style, file) => (modification time, plan)
  plans::LRU{Any, Tuple{Float64, Any}}
  lock::ReentrantLock
end
function PlanRegistry(; paths = String[], modules = Module[], maxplans::Integer = 3)
  return PlanRegistry(unique(String[normpath(abspath(p)) for p in paths]), unique(collect(Module, modules)),
                      LRU{Any, Tuple{Float64, Any}}(maxsize = maxplans), ReentrantLock())
end
Base.show(io::IO, r::PlanRegistry) =
  print(io, "PlanRegistry(", length(r.paths), " paths, modules ", join(map(string, r.modules), ", "), ")")

"""
    registry(m::AbstractModality)

Return the [`PlanRegistry`](@ref) of the modality `m`. Packages define it for their modality; the default throws an
`ArgumentError`. For a caller's style, the registry of its modality.
"""
registry(m::AbstractModality) =
  throw(ArgumentError("modality $(modalityname(m)) has no plan registry; define " *
                      "`AbstractImageReconstruction.registry(::$(typeof(m)))`"))
registry(style::AbstractPlanStyle) = registry(modality(style))

"""
    addplans!(m::AbstractPlanStyle, path::AbstractString)

Add the folder `path` to the plan folders of the registry of the modality `m`, or of the modality of a caller's
style `m`. It is searched first, before the folders added earlier. Packages call it in their `__init__`, also for a
modality they do not own. Return the registry.
"""
function addplans!(m::AbstractPlanStyle, path::AbstractString)
  r = registry(m)
  p = normpath(abspath(path))
  lock(r.lock) do
    filter!(!=(p), r.paths)
    pushfirst!(r.paths, p)
  end
  return r
end

"""
    addmodule!(m::AbstractPlanStyle, mod::Module)

Add `mod` and its submodules to the modules whose types and functions plans of the modality `m`, or of the
modality of a caller's style `m`, may contain. Packages call it in their `__init__`, also for a modality they do not
own. Return the registry. Registering `Base` lets plan files call any function of `Base`.
"""
function addmodule!(m::AbstractPlanStyle, mod::Module)
  r = registry(m)
  lock(() -> (mod in r.modules || push!(r.modules, mod)), r.lock)
  return r
end

"""
    RecoPlans(m::AbstractPlanStyle)

Return the names of the plans in the folders of the registry of the modality `m`, or of the modality of a caller's
style `m`, in the order in which they are searched.
"""
function RecoPlans(m::AbstractPlanStyle)
  names = String[]
  for path in lock(() -> copy(registry(m).paths), registry(m).lock)
    isdir(path) || continue
    for file in sort!(readdir(path))
      endswith(file, ".toml") && isfile(joinpath(path, file)) && push!(names, file[1:end-5])
    end
  end
  return unique!(names)
end

registeredmodules(style::AbstractPlanStyle) = (r = registry(style); lock(() -> copy(r.modules), r.lock))

# File of the plan `name` of the registry, or the file `name`
function planfile(style::AbstractPlanStyle, name::AbstractString)
  r = registry(style)
  for path in lock(() -> copy(r.paths), r.lock)
    file = joinpath(path, name * ".toml")
    isfile(file) && return file
  end
  isfile(name) && return normpath(abspath(name))
  names = RecoPlans(style)
  throw(ArgumentError("no plan `$name` in the registry of $(modalityname(modality(style))) and no file of that name" *
                      (isempty(names) ? "" : "; plans: " * join(map(n -> "`$n`", names), ", "))))
end
