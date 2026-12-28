# AbstractImageReconstruction.jl

*A framework for medical image reconstruction packages.*

AbstractImageReconstruction runs, configures, saves and loads image reconstructions. The reconstructions themselves come
from packages for an imaging modality, such as [CTReco.jl](https://github.com/JuliaImageRecon/CTReco.jl) for CT,
[MPIReco.jl](https://github.com/MagneticParticleImaging/MPIReco.jl) for magnetic particle imaging and
[MRIReco.jl](https://github.com/MagneticResonanceImaging/MRIReco.jl) for MRI.

Such a package offers its reconstructions by name. This documentation builds a small one for Radon data, whose forms are:

```@example home
include("literate/example/example_include_all.jl") # hide
data = sinograms # hide
RecoForms(Radon())
```

A form lists the settings of a reconstruction:

```@example home
form = RecoForm(Radon(), "iterative")
```

The settings are keywords of `reconstruct`:

```@example home
image = reconstruct(Radon(), "iterative", data; shape = (32, 32, 32), angles, iterations = 10)
size(image)
```

Some settings exchange a whole step of the reconstruction, here the method. The window belongs to the chosen method:

```@example home
RecoForm(Radon(), "direct")
```

## Layers

A reconstruction has up to three layers. Each one works without those above it:

| Layer | What it is | Written by |
|:------|:-----------|:-----------|
| [Form](generated/howto/by_name.md) | A flat list of settings with texts and limits, and choices that exchange whole steps, saved in a file with its plan | Package, or anyone who adapts a reconstruction |
| [Plan](generated/howto/setting.md) | The full tree of steps and settings, which can be incomplete, changed and saved | Package, or a script |
| [Algorithm](generated/tutorials/direct.md) | The steps with fixed settings, and the code that runs them | Package |

[Forms, Plans and Algorithms](explanation/layers.md) explains why there are three and which one is responsible for what.

## Finding the right page

- **Reconstructing with a package:** [Reconstruct by Name](generated/howto/by_name.md), then the documentation of the
  package for its data and settings.
- **Writing a package:** [Getting Started](generated/tutorials/getting_started.md) writes a small one on one page. The
  [tutorials](generated/tutorials/direct.md) build a larger one, from its first type to its forms. The how-to guides cover [state](generated/howto/constructors.md), [caching](generated/howto/caching.md),
  [plan files](generated/howto/registering.md) and [forms](generated/howto/forms.md).
- **Building a frontend or server:** [Show a Form in a Frontend](generated/howto/frontend.md), and
  [Observe and Link Properties](generated/howto/observing.md) for an editor of the whole plan.

## Installation

A reconstruction package installs AbstractImageReconstruction with it. To write one, add it with the package manager:

```julia
using Pkg
Pkg.add("AbstractImageReconstruction")
```
