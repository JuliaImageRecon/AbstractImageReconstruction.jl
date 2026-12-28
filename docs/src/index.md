# AbstractImageReconstruction.jl

*Abstract Interface for Medical Image Reconstruction Research Packages*

## Introduction

AbstractImageReconstruction.jl is a Julia package that serves as the core API for medical imaging packages. It provides an interface and type hierarchy to represent and implement image reconstruction algorithms, their parameters and runtime behavior. In particular, this package serves as the API of the Julia packages [MPIReco.jl](https://github.com/MagneticParticleImaging/MPIReco.jl).

The main design idea is:

* Algorithms (`AbstractImageReconstructionAlgorithm`) are runnable reconstructions. Their fields are their steps and settings, and their `perform` method passes the data through the steps.
* Parameters (`AbstractImageReconstructionParameters`) represent configurable processing steps. Parameters are callable objects that define how data is processed by an algorithm.
* Plans (`RecoPlan`) are mutable, serializable blueprints for algorithms and parameters that can be partially specified, inspected, modified, and built into concrete algorithms. They are a layer on top of algorithms: an algorithm constructed directly works fully without a plan.

Algorithms can be extended either by defining new parameter types (new processing steps) for existing algorithms, or by introducing new algorithm structs when a different sequence of steps is required.

## Features

* Reconstruction control flow defined with multiple dispatch on extensible and exchangeable type hierarchies
* Separation of data processing (callable parameter objects) and running (algorithms that run calls one at a time)
* Storing, loading, and manipulating of reconstruction algorithms with (partially) specified parameters via `RecoPlan`
* Observing and linking parameters of plans with `Observables.jl`
* Parameter sweeps and other generic utilities

## Installation

Within Julia, use the package manager:
```julia
using Pkg
Pkg.add("AbstractImageReconstruction")
```

AbstractImageReconstruction is not intended to be used alone, but together with an image reconstruction package that implements the provided interface, such as [MPIReco.jl](https://github.com/MagneticParticleImaging/MPIReco.jl).

## Using a reconstruction package

The actual construction of reconstruction algorithms depends on the implementation of the reconstruction package. The documentation of AbstractImageReconstruction mainly covers implementing such packages. With a package implemented with this interface, reconstructions can be performed as follows:

```julia
using AbstractImageReconstruction, MPIReco

params = ... # Setup reconstruction parameter
algo = ... # Setup chosen algorithm with params
raw = ... # Setup raw data

image = reconstruct(algo, raw)
```

An algorithm can be transformed into a `RecoPlan`. These are mutable and transparent wrappers around the nested types of the algorithm and its parameters, which can be saved and restored to and from TOML files of the algorithm's modality.

```julia
plan = toPlan(algo)
savePlan("example.toml", plan)
plan = loadPlan("example.toml", MPI())

algo2 = build(plan)
image2 = reconstruct(algo2, raw)
```

Unlike concrete algorithm instances, a `RecoPlan` may still be missing certain values of its properties. Furthermore, they can encode the structure of an image reconstruction algorithm without concrete parameterization. This allows users to preconfigure image reconstruction templates.

Properties of a `RecoPlan` are set by name, by path and by keywords, and errors name the property they concern. Each property has an `Observable` from `Observables.jl`, which calls listeners when it changes, and links derive a property from others while it is not set. This allows plans to provide default choices that depend on other parameters, and a GUI to show and edit a plan.

## Implementing a reconstruction package

A reconstruction package implements types that extend `AbstractImageReconstructionAlgorithm` and `AbstractImageReconstructionParameters`. This separation provides flexibility for different reconstruction strategies.

### Overview

- **Algorithms** (`AbstractImageReconstructionAlgorithm`): Combine steps and settings and run them with `perform`
- **Parameters** (`AbstractImageReconstructionParameters`): Handle data processing via callable interface (`param(AlgorithmType, inputs...)`)
- **RecoPlans**: Mutable, serializable blueprints for algorithms and parameters

Algorithms can be extended either by defining new parameter types (new processing steps) for existing algorithms, or by introducing new algorithm structs when a different sequence of steps is required.

### Getting started

Most of the remaining documentation of the package is presented in the form of a simple Radon-based image reconstruction package.

### Core concepts

#### Algorithms and parameters

Algorithms and parameters have a clear separation of concerns:

- **Algorithms** are structs whose fields are steps and settings. Their `perform` method passes the inputs through the steps. `reconstruct` runs the calls on one algorithm one at a time.
- **Parameters** handle data processing via callable interface (`param(AlgorithmType, inputs...)`). Steps receive the type of the algorithm without its type parameters.

Parameters can be composed using the `@chain` macro to create processing pipelines. See [Interface](generated/example/1_interface.md) for implementation details.

#### RecoPlan

`RecoPlan` serves as a mutable, serializable blueprint for algorithms and parameters:

- Can be partially specified (templates for reconstruction)
- Supports property modification and recursive setting
- Serialization to TOML, with `StructUtils.lower` and `lift` methods of a modality for its value types

See [Iterative Reconstruction Result](generated/example/5_iterative_result.md) for RecoPlan usage examples.

### Implementing algorithms

#### Essential macros

The package provides macros to reduce boilerplate:

- `@parameter` - Define parameter structs with keyword constructors and validation
- `@chain` - Chain multiple processing steps sequentially
- `@reconstruction` - Define algorithms with constructors and the hidden internals that `reconstruct` needs

See the [API](API/api.md) for complete documentation of these macros.

#### Required interface

Every algorithm implements:

- `AbstractImageReconstruction.perform(algo, inputs...)` - The reconstruction, called by `reconstruct`

When implementing custom algorithms without the provided macros, you must also implement:

- `AbstractImageReconstruction.internals(algo)` - Return the `AlgorithmInternals` that the algorithm holds
- A keyword constructor over the fields, which `build` uses

Optionally, `AbstractImageReconstruction.initstate(AlgorithmType, fields)` computes the state fields of an algorithm when it is constructed.

### Advanced topics

#### Saving and registering plans

Save and load plans as TOML files of a modality:

- `savePlan(io, plan, modality)` / `loadPlan(io, modality)`, with links, cache sizes and the version of the modality
- Types are looked up in the registered modules of the modality only
- Plans of older versions load where the package recovers them with `recovertype` and `recoverproperty`
- `StructUtils.lower` and `lift` of the modality or of a caller's style for custom values
- Plans as templates in the registry of a modality: `plannames`, `RecoPlan(modality, name)`, `reconstruct(modality, name, data)`
- See [Saving and Loading Plans](generated/howto/saving.md) and [Registering Plans](generated/howto/registering.md)

#### Setting properties

- Set properties by name, by path (`setpath!`) and with keywords (`setAll!`), flat or nested
- Errors are `PlanError`s with the path of the property; `setAll!` and `build` collect all errors of a plan
- See [Setting Properties](generated/howto/setting.md)

#### Observing and linking properties

- Attach listeners to properties with `Observables.on`, by name or by path
- Derive a property from others with `link!` while it is not set
- Connect listeners to interactive applications for generic reconstruction UIs
- See [Observing and Linking Properties](generated/howto/observing.md)

#### Forms

- Give users a short list of settings with texts, limits and choices, without the tree of the plan
- Save, load and list forms with their plans, as a base for scripts and frontends
- Reconstruct by the name of a form with its settings as keywords
- See [Forms](generated/howto/forms.md)

#### Constructors and state

Advanced construction patterns:

- `@validate` blocks for checking the fields of an algorithm
- `@state` fields computed by `initstate` when an algorithm is constructed, also as type parameters
- Custom constructors for type-dependent construction
- See [Constructors and State](generated/howto/constructors.md)

#### Multi-threading

Control parallel execution strategies:

- Calls on one algorithm run one at a time, and each call gets its own result
- `isready` and `wait` for online reconstructions that skip frames while busy
- Parallelization at algorithm level (separate instances) or processing step level
- See [Multi-Threading](generated/howto/multi_threading.md)

#### Parameter sweeps

Systematic exploration of reconstruction parameters:

- Iterate over RecoPlan templates with different parameter values
- `@plan_sweep` macro for convenient syntax
- Grid search with `Iterators.product` for parameter combinations
- Zipped sweeps with `Iterators.zip` for parallel parameter iteration
- See [Parameter Sweeps](generated/howto/sweeps.md)

### Complete examples

For a complete reconstruction package implementation:

- `OurRadonReco` - The example package (direct/iterative Radon reconstruction with [CTOperators.jl](https://github.com/JuliaImageRecon/CTOperators.jl))
- [CTReco.jl](https://github.com/JuliaImageRecon/CTReco.jl) - A CT reconstruction package built on AbstractImageReconstruction and CTOperators, early in its development, and a model for packages of other imaging modalities
- [MPIReco.jl](https://github.com/MagneticParticleImaging/MPIReco.jl) - Implementation for MPI

### API reference

See the [API](API/api.md) section for complete documentation of:
- All public functions and types
- Required methods for custom implementations
- Detailed macro documentation