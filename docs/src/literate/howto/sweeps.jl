include("../../literate/example/example_include_all.jl") #hide

# # Sweep Parameters
# A sweep gives one plan for each value of a property, for example to compare numbers of iterations or solvers. Several sweeps
# can be combined to a grid or run side by side. The sweeps of this page change this plan:
plan = RecoPlan(IterativeRadonAlgorithm;
  pre = RecoPlan(RadonPreprocessingParameters; frames = [1]),
  reco = RecoPlan(IterativeRadonReconstructionParameters; angles, shape, iterations = 10,
    penalties = [L2(0.001)], solver = CGNRSpec))

# ## Sweeping one property
# [`@plan_sweep`](@ref) takes an assignment to a property, with a vector of values:
sweep = @plan_sweep(plan.reco.iterations = [1, 2, 3])

# Iterating over it gives copies of the whole plan with one of the values. The plan itself does not change:
results = [reconstruct(build(p), sinograms) for p in sweep]
sweep[3].reco.iterations, plan.reco.iterations

# The left side has to start with a variable. `PlanSweep` is the same as a function, for a name in a variable:
length(PlanSweep(plan.reco, :iterations, [1, 2, 3]))

# ## Sweeping a grid
# `Iterators.product` combines every value of a sweep with every value of the others. `grid(i)` gives the values of the
# combination `i`, and `grid[i]` its plan:
iterations = @plan_sweep(plan.reco.iterations = [5, 10, 20])
solvers = @plan_sweep(plan.reco.solver = [CGNRSpec, FISTASpec])
grid = Iterators.product(iterations, solvers)
length(grid)
#-
[grid(i) for i in 1:length(grid)]

# ## Changing properties together
# `Iterators.zip` takes the first values of all sweeps, then the second ones. The sweeps need the same length. The values of
# this property are vectors, so the sweep has a vector of vectors:
penalties = @plan_sweep(plan.reco.penalties = [[L2(0.0001)], [L2(0.001)], [L2(0.01)]])
zipped = Iterators.zip(iterations, penalties)
[zipped(i) for i in 1:length(zipped)]

# ## Using several threads
# `Threads.@threads` needs indices, so the loop takes the plans by their number:
results = Vector{Any}(undef, length(zipped))
Threads.@threads for i in 1:length(zipped)
  results[i] = reconstruct(build(zipped[i]), sinograms)
end

# The figure shows the slice `z = 12` of the phantom and of the three reconstructions, from 5 iterations with the weakest
# penalty to 20 iterations with the strongest one:
fig = Figure()
plot_image(fig[1, 1], images[:, :, 12, 1]; title = "Phantom", colorrange = (0, 1))
for i in 1:length(zipped)
  plot_image(fig[1, i + 1], results[i][:, :, 12, 1]; title = "Combination $i", colorrange = (0, 1))
end
resize_to_layout!(fig)
fig

# All sweeps of a grid or zip change the same plan, and each one another property. Copies of a plan share its caches, see
# [Cache Results](caching.md).
