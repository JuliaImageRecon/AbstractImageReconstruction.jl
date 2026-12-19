export AbstractPlanStyle, AbstractModality, PlanRegistry, addplans!, addmodule!, plannames
@compat public modality, registry, modalityname, formatversion, migrate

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
then to those of AbstractImageReconstruction. The header of the file,
[`formatversion`](@ref AbstractImageReconstruction.formatversion) and
[`migrate`](@ref AbstractImageReconstruction.migrate) come from the modality, so a file is the same with either style.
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
    formatversion(m::AbstractModality)

Return the version of the plan files of the modality, an integer, by default 1. A package increases it when its plan
files change, for example when it renames a type or a property, and defines
[`migrate`](@ref AbstractImageReconstruction.migrate) from the previous version.
"""
formatversion(::AbstractModality) = 1

"""
    migrate(m::AbstractModality, ::Val{n}, dict) where {n}

Change the parsed TOML `dict` of a plan file of the modality `m` from format `n` to format `n + 1` and return it.
[`loadPlan`](@ref) calls it for each format from the format of the file up to
[`formatversion`](@ref AbstractImageReconstruction.formatversion), before any type is looked up. `dict` holds the
whole file: the header, the `"caches"` and the `"plan"` table.
[`renametype!`](@ref AbstractImageReconstruction.renametype!) and
[`renameproperty!`](@ref AbstractImageReconstruction.renameproperty!) cover the usual changes:

```julia
function AbstractImageReconstruction.migrate(::Radon, ::Val{1}, dict)
  AbstractImageReconstruction.renametype!(dict, "OurRadonReco.OldParameters" => "OurRadonReco.NewParameters")
  return AbstractImageReconstruction.renameproperty!(dict, "OurRadonReco.NewParameters", "n" => "count")
end
```
"""
function migrate(m::AbstractModality, ::Val{n}, dict) where {n}
  throw(PlanError("", "no migration of $(modalityname(m)) plans from format $n to format $(n + 1); define " *
                      "`AbstractImageReconstruction.migrate(::$(typeof(m)), ::Val{$n}, dict)`"))
end

"""
    PlanRegistry(; paths = String[], modules = Module[])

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
registry also keeps the plans that `reconstruct(m, name, data; cache = true)` loaded, see [`reconstruct`](@ref).
"""
struct PlanRegistry
  paths::Vector{String}
  modules::Vector{Module}
  # Plans loaded by `reconstruct(m, name, ...; cache = true)`: (style, file) => (modification time, plan)
  plans::Dict{Any, Tuple{Float64, Any}}
  lock::ReentrantLock
end
function PlanRegistry(; paths = String[], modules = Module[])
  return PlanRegistry(unique(String[normpath(abspath(p)) for p in paths]), unique(collect(Module, modules)),
                      Dict{Any, Tuple{Float64, Any}}(), ReentrantLock())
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
    plannames(m::AbstractPlanStyle)

Return the names of the plans in the folders of the registry of the modality `m`, or of the modality of a caller's
style `m`, in the order in which they are searched.
"""
function plannames(m::AbstractPlanStyle)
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
  names = plannames(style)
  throw(ArgumentError("no plan `$name` in the registry of $(modalityname(modality(style))) and no file of that name" *
                      (isempty(names) ? "" : "; plans: " * join(map(n -> "`$n`", names), ", "))))
end
