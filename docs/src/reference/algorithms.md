# Algorithms and Running

## Types and checks

```@docs
AbstractImageReconstruction.AbstractImageReconstructionAlgorithm
AbstractImageReconstruction.AbstractImageReconstructionParameters
AbstractImageReconstruction.validate!
AbstractImageReconstruction.ValidationError
```

## State

```@docs
AbstractImageReconstruction.initstate
```

## Running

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

## Converting parameters to keywords

```@docs
AbstractImageReconstruction.toKwargs(::AbstractImageReconstructionParameters)
AbstractImageReconstruction.fromKwargs
```
