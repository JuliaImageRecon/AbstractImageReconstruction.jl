include("../../literate/example/example_include_all.jl") #hide

# # Setting Properties
# Properties of a `RecoPlan` are set by name, by path and by keywords. All three check the value against the type of
# the field and convert it if needed. Errors are `PlanError`s with the path of the property, so that a frontend can
# show them at the right input.

# We use a plan with two iterative reconstructions of the example, a coarse and a fine one, in a two-step algorithm:
@reconstruction struct TwoStepRadonAlgorithm{C, F} <: AbstractImageReconstructionAlgorithm
  coarse::C
  fine::F
end
AbstractImageReconstruction.perform(algo::TwoStepRadonAlgorithm, data) = reconstruct(algo.fine, data)

iterative(iterations) = IterativeRadonAlgorithm(; pre = RadonPreprocessingParameters(frames = collect(1:3)),
  reco = IterativeRadonReconstructionParameters(; eltype = eltype(sinograms), shape, angles, iterations,
    reg = [L2Regularization(0.001)], solver = CGNR))
plan = toPlan(TwoStepRadonAlgorithm(; coarse = iterative(2), fine = iterative(10)))

# ## Setting by name and by path
# A property is set by name on its plan. A path names a property from any plan of the tree, as a string or as a
# vector of names and indices. Algorithms have no extra level:
plan.fine.reco.iterations = 20
getpath(plan, "fine.reco.iterations")
#-
setpath!(plan, [:coarse, :reco, :iterations], 3)
pathto(plan.coarse.reco)

# Entries of vectors of parameters are plans of the tree as well, and paths index them. For example, a parameter with a
# list of preprocessing steps:
@parameter struct PreprocessingSteps <: AbstractRadonPreprocessingParameters
  steps::Vector{AbstractRadonPreprocessingParameters}
end
steps_plan = toPlan(PreprocessingSteps(steps = [RadonPreprocessingParameters(frames = [1, 2]),
  RadonPreprocessingParameters(numAverages = 2)]))
getpath(steps_plan, "steps[2].numAverages")
#-
pathto(steps_plan.steps[1])

# ## Setting with keywords
# `setAll!` sets properties with keywords. A flat keyword sets every property of that name in the tree:
setAll!(plan; iterations = 5)
plan.coarse.reco.iterations, plan.fine.reco.iterations

# A `NamedTuple` for a property that holds a plan applies to that subtree only. The more specific keyword wins,
# regardless of the order in which the keywords are written:
setAll!(plan; coarse = (; iterations = 2), iterations = 30)
plan.coarse.reco.iterations, plan.fine.reco.iterations

# Plans and parameters given as keywords replace subtrees first; parameters are converted to plans. Then flat values
# reach into the new subtree, then nested ones:
setAll!(plan; frames = collect(1:2), coarse = (; pre = (; numAverages = 2)),
  pre = RadonPreprocessingParameters())
plan.coarse.pre.frames, plan.coarse.pre.numAverages, plan.fine.pre.numAverages

# Keywords can also be given as a `Dict` with `Symbol` or `String` keys:
setAll!(plan, Dict("iterations" => 12))
plan.fine.reco.iterations

# `RecoPlan(T; kwargs...)` follows the same rules, but sets only the plan's own properties. `frames` is a property of
# the preprocessing, not of the algorithm:
try
  RecoPlan(IterativeRadonAlgorithm; pre = RecoPlan(RadonPreprocessingParameters), frames = [1, 2])
catch err
  showerror(stdout, err)
end

# ## Handling errors
# A name that exists nowhere in the tree is skipped with a warning that suggests similar names, so that one set of
# keywords can serve several plans:
setAll!(plan; iteration = 3)
# A value that fits none of the properties of its name is an error. All keywords are checked before the first one is
# set and all errors are thrown together as `PlanErrors`, so on an error nothing changes:
try
  setAll!(plan; iterations = "many", solver = FISTA)
catch err
  showerror(stdout, err)
end
#-
plan.fine.reco.solver

# The fields of a `PlanError` hold the path of the property, the cause and the names involved. Here `err.names` holds
# the names available where the path breaks off, similar ones first:
err = try
  setpath!(plan, "fine.reco.iteratons", 3)
catch err
  err
end
err.path, err.names

# Printing a plan shows its values, the defaults of missing properties and which required properties have no value.
# `fielddoc` returns the docstring of a field, if it has one:
plan.fine.reco.solver = missing
plan.fine
#-
fielddoc(plan, "fine.pre.numAverages")
