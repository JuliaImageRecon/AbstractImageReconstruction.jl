# AbstractImageReconstruction

[![Build Status](https://github.com/JuliaImageRecon/AbstractImageReconstruction.jl/actions/workflows/CI.yml/badge.svg?branch=main)](https://github.com/JuliaImageRecon/AbstractImageReconstruction.jl/actions/workflows/CI.yml?query=branch%3Amain)

[![](https://img.shields.io/badge/docs-latest-blue.svg)](https://JuliaImageRecon.github.io/AbstractImageReconstruction.jl)

[![codecov.io](http://codecov.io/github/JuliaImageRecon/AbstractImageReconstruction.jl/coverage.svg?branch=main)](http://codecov.io/github/JuliaImageRecon/AbstractImageReconstruction.jl?branch=main)


AbstractImageReconstruction runs, configures, saves and loads medical image reconstructions. The reconstructions themselves
come from packages for an imaging modality, such as [CTReco.jl](https://github.com/JuliaImageRecon/CTReco.jl) for CT,
[MPIReco.jl](https://github.com/MagneticParticleImaging/MPIReco.jl) for magnetic particle imaging and
[MRIReco.jl](https://github.com/MagneticResonanceImaging/MRIReco.jl) for MRI.

## Usage

A package offers its reconstructions by name. With the package for Radon data that the
[documentation](https://JuliaImageRecon.github.io/AbstractImageReconstruction.jl) builds:

```julia
RecoForms(Radon())                      # the names of the reconstructions
form = RecoForm(Radon(), "iterative")   # the settings with their limits and choices

image = reconstruct(Radon(), "iterative", data; shape = (32, 32, 32), angles, iterations = 10)
```

There are three layers, and each one works without those above it:

* A **form** is a flat list of settings with texts and limits, for scripts and graphical interfaces. Its choices exchange
  whole steps of the reconstruction.
* A **plan** is the full tree of steps and settings. It can be incomplete, changed, observed and saved.
* An **algorithm** is ordinary Julia code with fixed settings. It can loop, branch and run other algorithms.

## Installation

A reconstruction package installs AbstractImageReconstruction with it. To write one, add it with the package manager:

```julia
using Pkg
Pkg.add("AbstractImageReconstruction")
```
