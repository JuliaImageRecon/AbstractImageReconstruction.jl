# Forms, Plans and Algorithms

## Going beyond a script

A reconstruction can be written as a script, and for a single experiment that is often enough. The script is harder to
pass on. Many people who reconstruct images can call a function with other values, but would not write an iterative
reconstruction with its preprocessing and calibration themselves. To change it, they have to know which lines hold
settings, which values make sense, and which of them depend on each other. A graphical interface has the same problem: it
needs a list of settings with texts and limits, not code.

This package lets an author write the reconstruction as freely as in a script, and gives everyone else a short list of
settings for it. Three layers lead from one to the other: algorithms, plans and forms.

## Writing algorithms as nested steps

**A reconstruction is a program.** The `perform` method of an algorithm is ordinary Julia code. It can pass data through
one step after the other, but also loop, branch, repeat a step until a result is good enough, or run another algorithm.
The package defines how an algorithm is called and configured, not what happens inside.

**A step is a type.** The steps are parameters: structs with settings and a method that processes data. Most steps have
alternatives, and each alternative has its own settings: FISTA has a step size, CGNR has none. As separate types, each
holds exactly the settings it uses. Someone who needs another alternative defines a type and its method. The algorithm
calls it like the others, without a change to the package.

**Each step holds its own values.** The same setting can need different values in different places. A measurement and its
calibration data often pass the same kind of preprocessing, for example with averages of 10 frames for the one and none for
the other. If all settings are in one flat dictionary, there is only one entry for the averages. The code then has to replace
the value of the user on the way to the calibration data, which the user does not see. With nested steps, both values exist,
can be read and are saved. No step changes a setting of another step.

Steps contain steps, and so the settings of an algorithm form a tree. A step also checks its own settings, and can cache
its own result: another number of iterations does not repeat the preprocessing.

A setting deserves a type of its own if it has alternatives with different settings, if several algorithms use it, or if its
result is worth caching. Otherwise a field is enough.

## Describing the tree with plans

Constructing such a tree by hand is tedious, and changing one value means constructing it again. A [`RecoPlan`](@ref)
describes the tree. It can be incomplete, its properties can be changed, observed and linked, and it is saved in a file.
Users change a prepared plan instead of constructing the tree. [`build`](@ref) turns it into the algorithm.

## Flattening the tree with forms

A plan still has the structure and the names of the code. A [`RecoForm`](@ref) is a flat list of the settings that matter,
with labels, units and limits that can be understood without the code.

Changing a number is not enough to configure a reconstruction, because steps have alternatives. A background correction can
be left out, subtract an average of empty frames, or interpolate between empty frames before and after the measurement. Each
alternative is a type with its own settings, so choosing another one replaces a part of the tree. In a form this is a
setting like the others: a choice.

Each alternative is a small form of its own, with a tree and the settings of this tree. The plan is one tree, the others are
loose, and choosing one puts it into the plan at the place of the choice:

```
 plan                                   loose trees
 ├─ pre                                 ├─ Interpolated
 │  ├─ averages                         │  ├─ framesBefore
 │  └─ background  <── one of these ──  │  └─ framesAfter
 └─ reco                                └─ Averaged
    └─ iterations                          └─ frames
```

A form is therefore a forest: it describes all algorithms that its choices can put together. Only the settings of the chosen
trees are shown and can be set. A replaced tree keeps its values until it is chosen again.

The author decides what two alternatives have in common. If both have a setting with the same key and
label, it is one setting for the user, and its value is kept when the choice changes. With another key or label the
values are separate.

A form is as easy to use as a flat dictionary, without its problem: it describes settings of the tree and does not replace
it. Each key says which property it sets, and two values of the same kind have two keys.

```
 form        keys: iterations, background, frames, ...
   |           sets values, puts chosen trees into the plan
 plan        paths: reco.iterations, pre.background.frames, ...
   |           build
 algorithm   steps with fixed settings
   |           reconstruct(algorithm, data)
 image
```

Each layer works without the one above it. An algorithm can be constructed directly, and a plan needs no form.

## Dividing the responsibilities

| Part | Is responsible for | Leaves to others |
|:-----|:-------------------|:-----------------|
| Parameters | Their computation, the check of their settings, their defaults | The other steps |
| Algorithm | The order of the steps, and what is kept between calls | The details of a step |
| Plan | Incomplete settings, paths, links, building | Any computation |
| Form | The settings that are shown, their texts, choices and sensible limits | Whether a combination works |
| Modality package | Data types, steps, algorithms, plans, forms, and how its own types are saved | Types it does not own |
| This package | Running, caching, building, files, and collecting errors | Any knowledge of a modality |
| Script or frontend | The data, the display, and when to reconstruct | The rules for settings |

Some boundaries are less obvious:

- **Setting or data.** Settings are fields, measured data are arguments of [`reconstruct`](@ref). Data that stay the same over
  many measurements, such as a system matrix, are a setting, so that results computed from them can be kept. Wrong settings
  are found in building the algorithm, problems with the data in reconstructing.
- **Check or limit.** The checks of [`@parameter`](@ref) reject what cannot work, for everyone. The limits of a form are a
  sensible range. A script can go beyond them with the plan.
- **Setup or run.** What depends only on settings can be computed once, as [state](../generated/howto/constructors.md). What
  depends on the data is computed by the steps.
- **Place of a default.** The type has the default if it is right nearly always, the plan file if it belongs to one
  reconstruction. If it follows from another setting, a [link](../generated/howto/observing.md) derives it.

The layers also differ in what they allow. A key stands for one setting of a form at any time. A plan
can have several properties of the same name, and [`setAll!`](@ref) sets all of them.
