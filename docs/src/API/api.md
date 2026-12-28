# API Reference
This page contains documentation of the public API of the AbstractImageReconstruction. In the Julia
REPL one can access this documentation by entering the help mode with `?`

## Core

Algorithms are constructed and run without plans; plans, modalities and plan files are layers on top.

### Algorithms and parameters

```@docs
AbstractImageReconstruction.AbstractImageReconstructionAlgorithm
AbstractImageReconstruction.AbstractImageReconstructionParameters
AbstractImageReconstruction.@reconstruction
AbstractImageReconstruction.@parameter
AbstractImageReconstruction.@chain
AbstractImageReconstruction.validate!
AbstractImageReconstruction.ValidationError
```

### State

```@docs
AbstractImageReconstruction.@state
AbstractImageReconstruction.initstate
```

### Running algorithms

```@docs
AbstractImageReconstruction.reconstruct
AbstractImageReconstruction.perform
AbstractImageReconstruction.algorithmtype
Base.isready(::AbstractImageReconstructionAlgorithm)
Base.wait(::AbstractImageReconstructionAlgorithm)
Base.lock(::Any, ::AbstractImageReconstructionAlgorithm)
```

Algorithms defined without `@reconstruction` hold an `AlgorithmInternals` and implement `internals`:

```@docs
AbstractImageReconstruction.AlgorithmInternals
AbstractImageReconstruction.internals
AbstractImageReconstruction.@reconstruction_internals
AbstractImageReconstruction.withinternals
```

### Caching

```@docs
AbstractImageReconstruction.@cached
AbstractImageReconstruction.CacheStore
AbstractImageReconstruction.withcaches
AbstractImageReconstruction.byidentity
AbstractImageReconstruction.bycontents
AbstractImageReconstruction.cachekey
AbstractImageReconstruction.cachesize!(::Union{CacheStore, AbstractImageReconstructionAlgorithm}, ::Symbol, ::Integer)
Base.empty!(::Union{CacheStore, AbstractImageReconstructionAlgorithm}, ::Symbol)
AbstractImageReconstruction.emptycaches!
AbstractImageReconstruction.cacheinfo
```

## Plans

```@docs
AbstractImageReconstruction.RecoPlan
AbstractImageReconstruction.toPlan
AbstractImageReconstruction.build
cachesize!(::RecoPlan, ::Symbol, ::Integer)
Base.propertynames(::RecoPlan)
Base.getproperty(::RecoPlan, ::Symbol)
Base.getindex(::RecoPlan, ::Symbol)
Base.setproperty!(::RecoPlan, ::Symbol, ::Any)
AbstractImageReconstruction.setAll!
AbstractImageReconstruction.clear!
Base.ismissing(::RecoPlan, ::Symbol)
AbstractImageReconstruction.isderived
Base.copy(::RecoPlan)
AbstractImageReconstruction.PlanError
AbstractImageReconstruction.PlanErrors
AbstractImageReconstruction.fielddoc
AbstractImageReconstruction.fielddefaults
```

### Paths

```@docs
AbstractImageReconstruction.getpath
AbstractImageReconstruction.setpath!
AbstractImageReconstruction.pathto
```

### Observing and linking

```@docs
Observables.on(::Any, ::RecoPlan, ::Symbol)
Observables.on(::Any, ::RecoPlan, ::Union{AbstractString, AbstractVector})
Observables.off(::RecoPlan, ::Symbol, ::Any)
AbstractImageReconstruction.link!
AbstractImageReconstruction.unlink!
```

### Tree

```@docs
AbstractImageReconstruction.parent(::RecoPlan)
AbstractImageReconstruction.parent!(::RecoPlan, ::AbstractRecoPlan)
AbstractImageReconstruction.parentproperty
AbstractImageReconstruction.parentproperties
```

## Modalities and plan files

### Modalities and registries

```@docs
AbstractImageReconstruction.AbstractModality
AbstractImageReconstruction.modality
AbstractImageReconstruction.PlanRegistry
AbstractImageReconstruction.registry
AbstractImageReconstruction.addplans!
AbstractImageReconstruction.addmodule!
AbstractImageReconstruction.plannames
AbstractImageReconstruction.modalityname
AbstractImageReconstruction.planversion
AbstractImageReconstruction.options
AbstractImageReconstruction.testplans
```

`RecoPlan(m, name)` and `reconstruct(m, name, data)` are documented with [`RecoPlan`](@ref) and
[`reconstruct`](@ref), `emptycaches!(m)` with [`emptycaches!`](@ref).

### Plan files

```@docs
AbstractImageReconstruction.savePlan
AbstractImageReconstruction.loadPlan
AbstractImageReconstruction.AbstractPlanStyle
AbstractImageReconstruction.StructUtils.lower(::AbstractImageReconstruction.AbstractPlanStyle, ::Any)
AbstractImageReconstruction.StructUtils.lift(::AbstractImageReconstruction.AbstractPlanStyle, ::Type{T}, ::Any) where {T}
AbstractImageReconstruction.recovertype
AbstractImageReconstruction.recoverproperty
AbstractImageReconstruction.SavedPlan
AbstractImageReconstruction.SavedValue
```

## Forms

```@docs
AbstractImageReconstruction.FormEntry
AbstractImageReconstruction.RecoForm
AbstractImageReconstruction.forms
Base.copy(::RecoForm)
AbstractImageReconstruction.saveForm
AbstractImageReconstruction.loadForm
AbstractImageReconstruction.getvalue
AbstractImageReconstruction.setvalue!
AbstractImageReconstruction.isactive
AbstractImageReconstruction.choice
```

## Miscellaneous

```@docs
AbstractImageReconstruction.toKwargs(::AbstractImageReconstructionParameters)
AbstractImageReconstruction.fromKwargs

```
