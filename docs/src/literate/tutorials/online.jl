include("../../literate/example/example_include_all.jl") #hide

# # Reconstruct Online
# An online reconstruction shows images while the measurement is running. If frames arrive faster than they are
# reconstructed, some have to be skipped. This tutorial shows two ways to do so.

# ## Slowing down the reconstruction
# How many frames are skipped depends on the speed of the computer. To get the same result every time, we add a preprocessing
# that waits for a signal. A real application does not need it:
@parameter struct WaitingParameters <: AbstractRadonPreprocessingParameters
  started::Channel{Nothing} = Channel{Nothing}(Inf)
  proceed::Channel{Nothing} = Channel{Nothing}(Inf)
end
function (params::WaitingParameters)(::Type{<:AbstractRadonAlgorithm}, data)
  put!(params.started, nothing)
  take!(params.proceed)
  return data
end

plan = RecoPlan(Radon(), "filtered"; angles, shape)
plan.pre = WaitingParameters()
algo = build(plan)
frames = [sinograms[:, :, :, i:i] for i in 1:5]
nothing #hide

# ## Skipping frames while the algorithm is busy
# `isready(algo)` is `false` while the algorithm reconstructs. A frame that arrives in this time is dropped:
function arrive!(tasks, algo, i)
  isready(algo) || return "frame $i skipped"
  push!(tasks, i => Threads.@spawn reconstruct(algo, frames[i]))
  return "frame $i started"
end
tasks = Pair{Int, Task}[]
arrive!(tasks, algo, 1)
#-
take!(algo.pre.started) # the reconstruction of frame 1 is running
arrive!(tasks, algo, 2)
#-
arrive!(tasks, algo, 3)

# `wait(algo)` returns when the reconstruction is done. The next frame is reconstructed again:
put!(algo.pre.proceed, nothing) # frame 1 can finish
wait(algo)
arrive!(tasks, algo, 4)
#-
put!(algo.pre.proceed, nothing) # frame 4 can finish
shown = [i => fetch(task) for (i, task) in tasks]
first.(shown)

# This is simple, but the image can be old: if the measurement stops after frame 3, frame 1 is the last one shown.

# ## Reconstructing the newest frame
# Alternatively, one task takes the frames from a channel. After each reconstruction it takes all frames that have arrived
# and continues with the last one:
function newest!(channel)
  item = take!(channel)
  while isready(channel)
    item = take!(channel)
  end
  return item
end
algo = build(plan)
arrived, images_out = Channel{Int}(Inf), Channel{Pair{Int, Any}}(Inf)
task = Threads.@spawn while true
  i = newest!(arrived)
  put!(images_out, i => reconstruct(algo, frames[i]))
end

put!(arrived, 1)
take!(algo.pre.started) # the reconstruction of frame 1 is running
foreach(i -> put!(arrived, i), 2:5) # the other frames arrive in the meantime
put!(algo.pre.proceed, nothing)
put!(algo.pre.proceed, nothing)
shown = [take!(images_out) for _ in 1:2]
first.(shown)

# The last image shown is that of the last frame. The figure shows the slice `z = 12` of both images:
fig = Figure()
for (column, (i, x)) in enumerate(shown)
  plot_image(fig[1, column], x[:, :, 12, 1]; title = "Frame $i", colorrange = (0, 1))
end
resize_to_layout!(fig)
fig

# In a graphical interface, the task shows the image instead of putting it into a channel, and ends when the measurement
# ends.

# ## Continuing
# An algorithm runs one call at a time, so frames of one algorithm never overlap.
# [Run Several Tasks](../howto/multi_threading.md) shows how to reconstruct in parallel.
