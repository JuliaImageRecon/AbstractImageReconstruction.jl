include("../../literate/example/example_include_all.jl") #hide

# # Multi-Threading
# `AbstractImageReconstruction` runs the calls on one algorithm one at a time. `reconstruct` waits for the turn of the algorithm, and calls run first in, first out.
# The motivation behind this choice is that the nature of computations within an algorithm heavily impacts if multi-threading is beneficial or not.
# For example, consider a GPU-accelerated reconstruction. There it might be faster to sequentially process all images on the GPU instead of processing them in parallel. Or consider the preprocessing step of the Radon example where we average our data. If we were to extend our algorithm to read sinograms from a file, it might be inefficient to partially read and average frames from the file in parallel.
# Instead it would be more efficient to read the required file in one go and then average the frames in parallel.
# Therefore, the actual runtime behavior is intended to be an implementation detail of an algorithm which is abstracted behind `reconstruct`.

# In the following we will explore the results of this design decision. If we consider an algorithm such as:
plan = RecoPlan(IterativeRadonAlgorithm,
  pre = RecoPlan(RadonPreprocessingParameters, frames = collect(1:5)),
  reco = RecoPlan(IterativeRadonReconstructionParameters, eltype = eltype(sinograms), shape = size(images)[1:3], angles = angles,
            iterations = 20, reg = [L2Regularization(0.001), PositiveRegularization()], solver = CGNR)
)
algo = build(plan)

# which acts on one frame at a time, we could in theory do:
# ```julia
# Threads.@threads for i = 1:size(sinograms, 4)
#  res = reconstruct(algo, sinograms[:, :, :, i:i])
#  # Store res
# end
# ```
# Since calls on one algorithm run one at a time, this will not actually run in parallel. Instead each task waits for the reconstructions that arrived before it to finish.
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

# ## Reconstructing online
# An online reconstruction receives frames from a running measurement. If the measurement is faster than the reconstruction, we can show the newest frame and skip the frames that arrive while the algorithm is busy.
# `isready(algo)` is `true` if no call of the algorithm is running or waiting, and `wait(algo)` blocks until that is the case.

# Our online algorithm reconstructs every frame it receives:
plan.pre.frames = Int64[]
online = build(plan)
frames = [sinograms[:, :, :, i:i] for i = 1:size(sinograms, 4)]

shown = Int[]
display_frame((index, image)) = push!(shown, index) # an application would display the image here

let running = nothing
  for (index, frame) in enumerate(frames)
    if isready(online)
      running === nothing || display_frame(fetch(running))
      running = Threads.@spawn (index, reconstruct(online, frame))
    end
    sleep(0.1) # the next frame arrives
  end
  running === nothing || display_frame(fetch(running))
end
shown

# The indices of the skipped frames:
setdiff(1:length(frames), shown)

# `shown` holds the indices of the frames whose reconstructions were displayed. The skipped frames arrived while the
# algorithm was busy; how many are skipped depends on how fast the reconstruction is compared to the measurement.

# The result of each call belongs to the task that made it. `isready` can change right after it was read; a call made then waits for its turn and is still correct.
# The order of the turns is the order in which the calls arrive at the algorithm. Tasks started at the same time, for example with `Threads.@spawn`, may arrive in either order.

# ## Multi-threaded steps
# To further improve the performance of the reconstruction, we could implement specific multi-threaded processing steps for our algorithms. As an example, we will implement parallel processing for the iterative solver:
@parameter struct ThreadedIterativeReconstructionParameters{T, S <: AbstractLinearSolver, R <: AbstractRegularization, N} <: AbstractIterativeRadonReconstructionParameters
  eltype::Type{T} = Float64
  solver::Type{S}
  iterations::Int64
  reg::Vector{R}
  shape::NTuple{N, Int64} 
  angles::Vector{Float64}
end
# Our parameters are identical to the iterative reconstruction parameters from the iterative example. We only differ in the type of the parameters. This allows us to dispatch on the type of the parameters and implement a different processing step for the threaded version:
function (params::ThreadedIterativeReconstructionParameters)(::Type{<:AbstractIterativeRadonAlgorithm}, op, data::AbstractArray{T, 4}) where {T}

  result = similar(data, params.shape..., size(data, 4))

  Threads.@threads for i = 1:size(data, 4)
    solver = createLinearSolver(params.solver, op; AHA = normalOperator(op), iterations = params.iterations, reg = params.reg)
    result[:, :, :, i] = solve!(solver, vec(data[:, :, :, i]))
  end

  return result
end

# We reuse the operator in all tasks but construct a solver for each task, since a solver keeps the state of its iteration.

# Our multi-threaded reconstruction can be constructed and used just like the single-threaded one:
plan.pre.frames = collect(1:size(sinograms, 4))
plan.reco = RecoPlan(ThreadedIterativeReconstructionParameters, eltype = eltype(sinograms), shape = size(images)[1:3], angles = angles,
            iterations = 20, reg = [L2Regularization(0.001), PositiveRegularization()], solver = CGNR)

algo = build(plan)
imag_iter = reconstruct(algo, sinograms)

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
