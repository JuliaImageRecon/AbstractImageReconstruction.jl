# Plans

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

## Paths

```@docs
AbstractImageReconstruction.getpath
AbstractImageReconstruction.setpath!
AbstractImageReconstruction.pathto
```

## Observing and linking

```@docs
Observables.on(::Any, ::RecoPlan, ::Symbol)
Observables.on(::Any, ::RecoPlan, ::Union{AbstractString, AbstractVector})
Observables.off(::RecoPlan, ::Symbol, ::Any)
AbstractImageReconstruction.link!
AbstractImageReconstruction.unlink!
```

## Tree

```@docs
AbstractImageReconstruction.parent(::RecoPlan)
AbstractImageReconstruction.parent!(::RecoPlan, ::AbstractRecoPlan)
AbstractImageReconstruction.parentproperty
AbstractImageReconstruction.parentproperties
```

## Sweeps

```@docs
AbstractImageReconstruction.PlanSweep
AbstractImageReconstruction.@plan_sweep
```
