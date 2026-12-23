include("../../literate/example/example_include_all.jl") #hide

# # Observing and Linking Properties
# Each property of a `RecoPlan` has an `Observable` from [Observables.jl](https://github.com/JuliaGizmos/Observables.jl),
# a container that calls listeners whenever its value changes. A frontend uses them to show a plan and to follow its
# changes. Links derive the value of a property from other properties, for example a default that depends on the data.
# For the `Observables` API itself see the [package](https://juliagizmos.github.io/Observables.jl/stable/) and
# [Makie](https://docs.makie.org/stable/explanations/observables) documentation.

# We use a plan of the iterative algorithm of the example:
using Observables
plan = RecoPlan(IterativeRadonAlgorithm;
  pre = RecoPlan(RadonPreprocessingParameters; frames = collect(1:3)),
  reco = RecoPlan(IterativeRadonReconstructionParameters; angles, shape, iterations = 10,
    reg = [L2Regularization(0.001)], solver = CGNR))

# ## Listening to a property
# `plan[:name]` returns the `Observable` of a property, and `on(f, plan, :name)` adds a listener to it. Our listener
# records the number of frames:
plan.pre[:frames]
#-
frames_seen = Any[]
on(plan.pre, :frames) do frames
  push!(frames_seen, length(frames))
end
plan.pre.frames = collect(1:4);
#-
frames_seen

# Writing into the `Observable` directly (`plan.pre[:frames][] = x`) is not supported, because it skips the type check
# and the links; set properties through the plan.

# ## Listening by path
# A listener added to an `Observable` stays with that `Observable`. If the subtree that holds it is replaced, the listener
# observes the old subtree:
old_pre = plan.pre
plan.pre = RecoPlan(RadonPreprocessingParameters; frames = collect(1:2))
old_pre.frames = collect(1:5);
#-
frames_seen

# A listener added with a path, see [`getpath`](@ref), follows the path instead. When a subtree on the path is replaced,
# it observes the property of the new subtree and is called with its value:
path_seen = Any[]
on(n -> push!(path_seen, n), plan, "pre.numAverages")
plan.pre = RecoPlan(RadonPreprocessingParameters; frames = collect(1:4), numAverages = 2)
plan.pre.numAverages = 4;
#-
path_seen

# ## Telling the states apart
# A property is set, derived or missing. A missing property has no value, and `build` leaves it out so that the default
# of the constructor applies. Printing a plan shows defaults in a muted form and marks required properties without
# value, here the solver:
plan.reco.eltype = missing
plan.reco.solver = missing
ismissing(plan.reco, :eltype)
#-
plan.reco
#-
plan.reco.solver = CGNR;

# ## Linking properties
# A link derives the value of a property from other properties while the property is not set. For example, we average
# all selected frames into one, unless the user chooses another number of averages:
plan.pre.numAverages = missing
link!(length, plan.pre, :numAverages, plan.pre, :frames)
plan.pre.numAverages
#-
isderived(plan.pre, :numAverages)

# When a source changes, the derived value is computed again and the listeners of the target are notified. Listeners
# are notified once the plan is consistent, so a listener may read other properties: this one reads the derived number
# of averages whenever the frames change.
averages_seen = Any[]
on(_ -> push!(averages_seen, plan.pre.numAverages), plan, "pre.frames")
empty!(path_seen)
plan.pre.frames = collect(1:3);
#-
path_seen, averages_seen

# A set value wins over the link. Setting the property to `missing` removes the set value, and the property is derived
# again:
plan.pre.numAverages = 1
plan.pre.frames = collect(1:5)
plan.pre.numAverages
#-
plan.pre.numAverages = missing
plan.pre.numAverages

# A link can have several sources, in any plan of the tree; the function gets their values in order. For illustration,
# we derive the number of iterations from the number of frames per average:
plan.reco.iterations = missing
link!((frames, n) -> 10 * length(frames) ÷ n, plan.reco, :iterations, (plan.pre, :frames), (plan.pre, :numAverages))
plan.reco.iterations

# Derived values are checked and converted like set ones. If a source is missing or does not exist, the derived value
# is `missing`. Printing a plan shows derived properties and their sources:
plan

# A link is stored with the paths of its sources relative to the target. So it stays valid when the subtree holding a
# source is replaced, in copies and in the plans of sweeps. A link belongs to its property: the link of `numAverages`
# goes with the replaced plan.
plan.pre = RecoPlan(RadonPreprocessingParameters; frames = collect(1:2), numAverages = 1)
plan.reco.iterations
#-
plan_copy = copy(plan)
plan_copy.pre.frames = collect(1:4)
plan_copy.reco.iterations

# If the function of a link throws or returns a value of a wrong type, the change that caused it is undone and a
# `PlanError` names the target and the sources. Here the number of iterations cannot be derived for zero averages:
try
  plan.pre.numAverages = 0
catch err
  showerror(stdout, err)
end
#-
plan.pre.numAverages, plan.reco.iterations

# A link that would make a property depend on itself is an error:
try
  link!(identity, plan.pre, :frames, plan.reco, :iterations)
catch err
  showerror(stdout, err)
end

# Plan files hold links by the name of their function, so a link saved to a file needs a function with a name, see
# [Saving and Loading Plans](saving.md).

# ## Clearing and copying
# `clear!` sets all properties to `missing`, and nested plans are kept and cleared. Each property keeps its
# `Observable`, its listeners and its link; listeners are notified with `missing`:
empty!(path_seen)
clear!(plan)
path_seen
#-
plan.pre.frames = collect(1:3)
plan.pre.numAverages = 1
plan.reco.iterations

# `copy` takes the values, links and cached results of a plan, but no listeners. The plans of sweeps are copies, so
# they do not notify a frontend:
empty!(path_seen)
plan_copy = copy(plan)
plan_copy.pre.numAverages = 4
path_seen

# `unlink!` removes a link. A derived value is removed with it, a set value stays:
unlink!(plan.reco, :iterations)
ismissing(plan.reco, :iterations)
