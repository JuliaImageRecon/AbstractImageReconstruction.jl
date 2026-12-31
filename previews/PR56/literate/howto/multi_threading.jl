include("../../literate/example/example_include_all.jl") #hide

# # Run Several Tasks
# An algorithm runs one call at a time, and other calls on it wait. This page shows how to reconstruct in parallel anyway: with
# an algorithm per task, or with a step that uses several threads.
#
# How a reconstruction uses threads is a decision of the algorithm. A GPU is often faster if the images are reconstructed one
# after the other, and a file is read faster in one go than by several tasks. So `reconstruct` does not start tasks itself.

# ## Calling one algorithm from several tasks
# We use a plan of the iterative algorithm:
plan = RecoPlan(IterativeRadonAlgorithm;
  pre = RecoPlan(RadonPreprocessingParameters; frames = collect(1:5)),
  reco = RecoPlan(IterativeRadonReconstructionParameters; shape, angles, iterations = 20,
    penalties = [L2(0.001)], constraints = [PositiveProjection()], solver = CGNRSpec))
nothing #hide

# In this loop, the tasks wait for each other, so it is not faster than one without threads. Each call returns its own result.
# If several calls wait, any of them can run next. To reconstruct frames in order, make the calls from one task, as in
# [Reconstruct Online](../tutorials/online.md).
# ```julia
# algo = build(plan)
# Threads.@threads for i in 1:size(sinograms, 4)
#   results[i] = reconstruct(algo, sinograms[:, :, :, i:i])
# end
# ```

# ## Building an algorithm per task
# Algorithms built from the same plan are independent and run in parallel. Each one needs its own memory:
# ```julia
# Threads.@threads for i in 1:size(sinograms, 4)
#   results[i] = reconstruct(build(plan), sinograms[:, :, :, i:i])
# end
# ```

# ## Using threads in a step
# A step can also use several threads itself. Because steps contain other steps, this can be a type that runs any iterative
# step with one task per frame:
@parameter struct ThreadedFramesParameters{R <: AbstractIterativeRadonReconstructionParameters} <: AbstractIterativeRadonReconstructionParameters
  shape::NTuple{3, Int64}
  angles::Vector{Float64}
  frame::R
end
function (params::ThreadedFramesParameters)(algoT::Type{<:AbstractIterativeRadonAlgorithm}, op, data::AbstractArray{T, 4}) where {T}
  tasks = [Threads.@spawn params.frame(algoT, op, data[:, :, :, i:i]) for i in axes(data, 4)]
  return cat(fetch.(tasks)...; dims = 4)
end

# All tasks share the projector, and each one has its own solver, because a solver keeps the state of its iteration. The
# algorithm reads `shape` and `angles` of its step, so the new type has them as well. The previous step becomes a part of the
# new one:
plan.reco = RecoPlan(ThreadedFramesParameters; shape, angles, frame = copy(plan.reco))
image = reconstruct(build(plan), sinograms)
size(image)

# The figure shows the slice `z = 12` of the first and the last frame, the phantom above and the reconstruction below:
fig = Figure()
for (column, i) in enumerate((1, 5))
  plot_image(fig[1, column], images[:, :, 12, i]; title = "Phantom, frame $i", colorrange = (0, 1))
  plot_image(fig[2, column], image[:, :, 12, i]; title = "Reconstruction, frame $i", colorrange = (0, 1))
end
resize_to_layout!(fig)
fig

# TomographicProblems can also solve the frames in parallel, with its executor `Threaded`.
