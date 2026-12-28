include("../../literate/example/example_include_all.jl") #hide

# # Run Several Tasks
# `AbstractImageReconstruction` runs the calls on one algorithm one at a time. `reconstruct` waits until the algorithm is free.
# The motivation behind this choice is that the nature of computations within an algorithm heavily impacts if multi-threading is beneficial or not.
# For example, consider a GPU-accelerated reconstruction. There it might be faster to sequentially process all images on the GPU instead of processing them in parallel. Or consider the preprocessing step of the Radon example where we average our data. If we were to extend our algorithm to read sinograms from a file, it might be inefficient to partially read and average frames from the file in parallel.
# Instead it would be more efficient to read the required file in one go and then average the frames in parallel.
# Therefore, the actual runtime behavior is intended to be an implementation detail of an algorithm which is abstracted behind `reconstruct`.

# In the following we will explore the results of this design decision. If we consider an algorithm such as:
plan = RecoPlan(IterativeRadonAlgorithm,
  pre = RecoPlan(RadonPreprocessingParameters, frames = collect(1:5)),
  reco = RecoPlan(IterativeRadonReconstructionParameters, shape = size(images)[1:3], angles = angles,
            iterations = 20, penalties = [L2(0.001)], constraints = [PositiveProjection()], solver = CGNRSpec)
)
algo = build(plan)

# which acts on one frame at a time, we could in theory do:
# ```julia
# Threads.@threads for i = 1:size(sinograms, 4)
#  res = reconstruct(algo, sinograms[:, :, :, i:i])
#  # Store res
# end
# ```
# Since calls on one algorithm run one at a time, this will not actually run in parallel. Instead the tasks wait for each other, in no defined order.
# Each call returns its own result, so no task receives the result of another one.

# If a user wants to explicitly use multi-threading, we could use the plan to create a new algorithm for each task:
# ```julia
# Threads.@threads for i = 1:size(sinograms, 4)
#   algo = build(plan)
#   res = reconstruct(algo, sinograms[:, :, :, i:i])
#   # Store res
# end
# ```
# This way each task has its own algorithm and can run in parallel. As mentioned before, this parallelization might not be the most efficient parallel reconstruction, both in terms of memory and runtime.

# The result of each call belongs to the task that made it. If several calls wait, any of them can run next. To reconstruct
# frames in order, make the calls from one task, as in [Reconstruct Online](../tutorials/online.md).

# ## Multi-threaded steps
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
plan.pre.frames = collect(1:size(sinograms, 4))
plan.reco = RecoPlan(ThreadedFramesParameters; shape = size(images)[1:3], angles, frame = copy(plan.reco))
algo = build(plan)
imag_iter = reconstruct(algo, sinograms)
size(imag_iter)

# TomographicProblems can also solve the frames in parallel, with its executor `Threaded`.

# The figure shows all five frames at slice `z = 12`, one row per frame: the phantom, the sinogram and the
# reconstruction with the threaded solver step.
fig = Figure()
for i = 1:5
  plot_image(fig[i,1], images[:, :, 12, i])
  plot_image(fig[i,2], sinograms[:, 12, :, i])
  plot_image(fig[i,3], imag_iter[:, :, 12, i])
end
resize_to_layout!(fig)
fig
