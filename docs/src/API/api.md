# API Reference
This page contains documentation of the public API of the AbstractImageReconstruction. In the Julia
REPL one can access this documentation by entering the help mode with `?`

## Algorithms and Parameters

```@docs
AbstractImageReconstruction.AbstractImageReconstructionAlgorithm
AbstractImageReconstruction.AbstractImageReconstructionParameters
AbstractImageReconstruction.@reconstruction
AbstractImageReconstruction.@state
AbstractImageReconstruction.@parameter
AbstractImageReconstruction.@chain
AbstractImageReconstruction.validate!
```

## Running Algorithms

```@docs
AbstractImageReconstruction.reconstruct
AbstractImageReconstruction.perform
AbstractImageReconstruction.prepare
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
```

## Caching

```@docs
AbstractImageReconstruction.@cached
AbstractImageReconstruction.byidentity
AbstractImageReconstruction.bycontents
AbstractImageReconstruction.cachekey
AbstractImageReconstruction.cachesize!
Base.empty!(::Union{RecoPlan, AbstractImageReconstructionAlgorithm}, ::Symbol)
AbstractImageReconstruction.emptycaches!
AbstractImageReconstruction.cacheinfo
```

## RecoPlan

```@docs
AbstractImageReconstruction.RecoPlan
AbstractImageReconstruction.toPlan
AbstractImageReconstruction.build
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

## Modalities and registries

```@docs
AbstractImageReconstruction.AbstractModality
AbstractImageReconstruction.modality
AbstractImageReconstruction.PlanRegistry
AbstractImageReconstruction.registry
AbstractImageReconstruction.addplans!
AbstractImageReconstruction.addmodule!
AbstractImageReconstruction.plannames
AbstractImageReconstruction.modalityname
AbstractImageReconstruction.options
AbstractImageReconstruction.testplans
```

`RecoPlan(m, name)` and `reconstruct(m, name, data)` are documented with [`RecoPlan`](@ref) and
[`reconstruct`](@ref), `emptycaches!(m)` with [`emptycaches!`](@ref).

## Plan files

```@docs
AbstractImageReconstruction.savePlan
AbstractImageReconstruction.loadPlan
AbstractImageReconstruction.AbstractPlanStyle
AbstractImageReconstruction.StructUtils.lower(::AbstractImageReconstruction.AbstractPlanStyle, ::Any)
AbstractImageReconstruction.StructUtils.lift(::AbstractImageReconstruction.AbstractPlanStyle, ::Type{T}, ::Any) where {T}
AbstractImageReconstruction.formatversion
AbstractImageReconstruction.migrate
AbstractImageReconstruction.renametype!
AbstractImageReconstruction.renameproperty!
```

## Miscellaneous

```@docs
AbstractImageReconstruction.toKwargs(::AbstractImageReconstructionParameters)
AbstractImageReconstruction.fromKwargs

```
