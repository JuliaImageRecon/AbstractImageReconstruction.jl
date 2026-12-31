using AbstractImageReconstruction
using AbstractImageReconstruction.Observables
using AbstractImageReconstruction.AbstractTrees
using Test
using RegularizedLeastSquares
using TOML
using AbstractImageReconstruction.ScopedValues
using AbstractImageReconstruction.StructUtils

const AIR = AbstractImageReconstruction

include(joinpath(@__DIR__(), "..", "docs", "src", "literate", "example", "example_include_all.jl"))

abstract type AbstractTestBase <: AbstractImageReconstructionAlgorithm end
abstract type AbstractTestParameters <: AbstractImageReconstructionParameters end

# Helpers shared by the test files

"""
    run_with_timeout(f; timeout = 10.0)

Run `f()` in a task and return `(:ok, result)`, `(:error, exception)` or `(:timeout, nothing)`. A test that deadlocks
fails instead of hanging the suite.
"""
function run_with_timeout(f; timeout = 10.0)
  task = Threads.@spawn try
    (:ok, f())
  catch err
    (:error, err)
  end
  status = timedwait(() -> istaskdone(task), timeout; pollint = 0.01)
  status === :ok || return (:timeout, nothing)
  return fetch(task)
end

"""
    wait_until(cond; timeout = 10.0)

Poll `cond()` until it is `true`. Return `true` on success and `false` after `timeout` seconds.
"""
wait_until(cond; timeout = 10.0) = timedwait(cond, timeout; pollint = 0.005) === :ok

"""
    settle()

Yield repeatedly so that tasks started with `@async` on this thread run until they block.
"""
settle() = for _ in 1:50
  yield()
end

"""
    task_exception(task)

Return the exception a finished task failed with, unwrapping nested `TaskFailedException`s, or `nothing`.
"""
function task_exception(task)
  istaskfailed(task) || return nothing
  err = task.exception
  while err isa TaskFailedException
    err = err.task.exception
  end
  return err
end

"""
    root_exception(err)

Unwrap nested `TaskFailedException`s and return the exception that caused them.
"""
function root_exception(err)
  while err isa TaskFailedException
    err = err.task.exception
  end
  return err
end

"""
    definition_error(ex)

Evaluate the definition `ex` in `Main` and return the error it throws (unwrapped from `LoadError`), or `nothing`.
"""
function definition_error(ex)
  try
    Core.eval(Main, ex)
  catch err
    return err isa LoadError ? err.error : err
  end
  return nothing
end

"""
    expansion_error(ex)

Expand the macro call `ex` in `Main` and return the error thrown during expansion (unwrapped from `LoadError`), or
`nothing` if expansion succeeds.
"""
function expansion_error(ex)
  try
    macroexpand(Main, ex)
  catch err
    return err isa LoadError ? err.error : err
  end
  return nothing
end

@testset "AbstractImageReconstruction.jl" begin
  include("algorithm_api.jl")
  include("algorithm_state.jl")
  include("algorithm_running.jl")
  include("caching.jl")
  include("construction.jl")
  include("reco_plan.jl")
  include("struct_transforms.jl")
  include("reco_plan_sweeps.jl")
  include("plan_testtypes.jl")
  include("plan_states.jl")
  include("plan_links.jl")
  include("plan_paths.jl")
  include("plan_keywords.jl")
  # Each in a testset of its own, so that an error while loading one does not skip the others
  @testset "m4_testtypes.jl" begin include("m4_testtypes.jl") end
  @testset "plan_files.jl" begin include("plan_files.jl") end
  @testset "plan_roundtrip.jl" begin include("plan_roundtrip.jl") end
  @testset "plan_recovery.jl" begin include("plan_recovery.jl") end
  @testset "modalities.jl" begin include("modalities.jl") end
  @testset "reco_forms.jl" begin include("reco_forms.jl") end
end
