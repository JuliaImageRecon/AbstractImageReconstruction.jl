# Modalities and Files

## Modalities and registries

```@docs
AbstractImageReconstruction.AbstractModality
AbstractImageReconstruction.modality
AbstractImageReconstruction.PlanRegistry
AbstractImageReconstruction.registry
AbstractImageReconstruction.addplans!
AbstractImageReconstruction.addmodule!
AbstractImageReconstruction.RecoPlans
AbstractImageReconstruction.modalityname
AbstractImageReconstruction.planversion
AbstractImageReconstruction.options
AbstractImageReconstruction.testplans
```

`RecoPlan(m, name)` and `reconstruct(m, name, data)` are documented with [`RecoPlan`](@ref) and
[`reconstruct`](@ref), `emptycaches!(m)` with [`emptycaches!`](@ref) and
`cachesize!(m, n)` below.

```@docs
AbstractImageReconstruction.cachesize!(::AbstractPlanStyle, ::Integer)
```

## Plan files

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
