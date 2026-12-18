# Running algorithms: turns, order, errors, nesting. Every test that could deadlock waits with a timeout.

# Records the order in which calls start. A call whose input has a gate waits for the gate inside its run.
@reconstruction struct RunGatedAlgo <: AbstractTestBase
  started::Vector{Any} = Any[]
  gates::Dict{Any, Base.Event} = Dict{Any, Base.Event}()
  loglock::ReentrantLock = ReentrantLock()
end
struct RunTestError <: Exception
  value::Any
end
function AIR.perform(algo::RunGatedAlgo, id)
  lock(algo.loglock) do
    push!(algo.started, id)
  end
  haskey(algo.gates, id) && wait(algo.gates[id])
  id isa RunTestError && throw(id)
  return id
end
started(algo::RunGatedAlgo) = lock(() -> copy(algo.started), algo.loglock)

# Counts calls that run at the same time
@reconstruction struct RunCountingAlgo <: AbstractTestBase
  active::Threads.Atomic{Int} = Threads.Atomic{Int}(0)
  maxactive::Threads.Atomic{Int} = Threads.Atomic{Int}(0)
end
function AIR.perform(algo::RunCountingAlgo, x)
  n = Threads.atomic_add!(algo.active, 1) + 1
  Threads.atomic_max!(algo.maxactive, n)
  sleep(0.001)
  Threads.atomic_sub!(algo.active, 1)
  return 2x
end

# Start a gated first call and wait until it runs
function start_blocked(algo::RunGatedAlgo, id = 1)
  gate = Base.Event()
  algo.gates[id] = gate
  task = @async reconstruct(algo, id)
  @test wait_until(() -> id in started(algo))
  return task, gate
end

# Queue a call behind the running one; `settle` lets it take its ticket before the next call arrives
function queue_call(f)
  task = @async f()
  settle()
  return task
end

@testset "Running" begin

  @testset "isready and wait" begin
    algo = RunGatedAlgo()
    @test isready(algo)
    wait(algo) # returns at once
    @test reconstruct(algo, :a) == :a
    @test isready(algo)

    t1, gate = start_blocked(algo)
    @test !isready(algo)
    waiter = @async wait(algo)
    settle()
    @test !istaskdone(waiter)
    # A queued call also keeps the algorithm busy
    t2 = queue_call(() -> reconstruct(algo, 2))
    @test !isready(algo)
    notify(gate)
    @test wait_until(() -> istaskdone(waiter))
    @test wait_until(() -> istaskdone(t2))
    @test isready(algo)
    @test fetch(t1) == 1
    @test fetch(t2) == 2
  end

  @testset "Each call gets its own result" begin
    algo = RunCountingAlgo()
    tasks = [Threads.@spawn reconstruct(algo, i) for i in 1:50]
    @test timedwait(() -> all(istaskdone, tasks), 30.0) === :ok
    @test [fetch(t) for t in tasks] == 2 .* (1:50)
    # Calls on one algorithm run one at a time
    @test algo.maxactive[] == 1
    @test isready(algo)

    status, result = run_with_timeout(() -> asyncmap(i -> reconstruct(algo, i), 1:20))
    @test status === :ok
    @test result == 2 .* (1:20)
  end

  @testset "Calls on different algorithms run independently" begin
    algo1 = RunGatedAlgo()
    algo2 = RunGatedAlgo()
    t1, gate = start_blocked(algo1)
    status, result = run_with_timeout(() -> reconstruct(algo2, :other); timeout = 5.0)
    @test status === :ok
    @test result == :other
    notify(gate)
    @test wait_until(() -> istaskdone(t1))
  end

  @testset "First in, first out" begin
    algo = RunGatedAlgo()
    t1, gate = start_blocked(algo)
    tasks = [queue_call(() -> reconstruct(algo, i)) for i in 2:8]
    @test started(algo) == [1]
    @test !any(istaskdone, tasks)
    notify(gate)
    @test timedwait(() -> all(istaskdone, tasks), 10.0) === :ok
    @test started(algo) == collect(1:8)
    @test [fetch(t) for t in tasks] == collect(2:8)
    @test isready(algo)
  end

  @testset "A throwing call passes the turn on" begin
    algo = RunGatedAlgo()
    err = RunTestError(1)
    gate = Base.Event()
    algo.gates[err] = gate
    t1 = @async reconstruct(algo, err)
    @test wait_until(() -> err in started(algo))
    t2 = queue_call(() -> reconstruct(algo, 2))
    t3 = queue_call(() -> reconstruct(algo, 3))
    notify(gate)
    @test timedwait(() -> istaskdone(t2) && istaskdone(t3), 10.0) === :ok
    @test task_exception(t1) == err
    @test fetch(t2) == 2
    @test fetch(t3) == 3
    @test started(algo) == [err, 2, 3]
    @test isready(algo)

    # Sequential calls after an error
    @test_throws RunTestError reconstruct(algo, RunTestError(2))
    status, result = run_with_timeout(() -> reconstruct(algo, 4))
    @test status === :ok
    @test result == 4
  end

  @testset "An interrupted waiting call passes the turn on" begin
    algo = RunGatedAlgo()
    t1, gate = start_blocked(algo)
    t2 = queue_call(() -> reconstruct(algo, 2))
    t3 = queue_call(() -> reconstruct(algo, 3))
    t4 = queue_call(() -> reconstruct(algo, 4))
    t5 = queue_call(() -> reconstruct(algo, 5))

    # Interrupt the next waiting call and one further back
    schedule(t2, InterruptException(); error = true)
    schedule(t4, InterruptException(); error = true)
    @test wait_until(() -> istaskdone(t2) && istaskdone(t4))
    @test task_exception(t2) isa InterruptException
    @test task_exception(t4) isa InterruptException
    @test !isready(algo)

    notify(gate)
    @test timedwait(() -> istaskdone(t3) && istaskdone(t5), 10.0) === :ok
    @test fetch(t3) == 3
    @test fetch(t5) == 5
    @test started(algo) == [1, 3, 5]
    @test isready(algo)

    # The queue keeps working
    status, result = run_with_timeout(() -> reconstruct(algo, 6))
    @test status === :ok
    @test result == 6
  end

  @testset "An interrupted waiting call at the end of the queue" begin
    algo = RunGatedAlgo()
    t1, gate = start_blocked(algo)
    t2 = queue_call(() -> reconstruct(algo, 2))
    schedule(t2, InterruptException(); error = true)
    @test wait_until(() -> istaskdone(t2))
    notify(gate)
    @test wait_until(() -> istaskdone(t1))
    @test wait_until(() -> isready(algo))
    status, result = run_with_timeout(() -> reconstruct(algo, 3))
    @test status === :ok
    @test result == 3
    @test started(algo) == [1, 3]
  end

  @testset "lock(f, algo)" begin
    algo = RunGatedAlgo()
    @test lock(() -> :value, algo) == :value
    @test isready(algo)

    # lock waits for its turn in the same queue
    t1, gate = start_blocked(algo)
    lock_task = queue_call(() -> lock(algo) do
      lock(() -> push!(algo.started, :lock), algo.loglock)
      return :locked
    end)
    t3 = queue_call(() -> reconstruct(algo, 3))
    @test started(algo) == [1]
    notify(gate)
    @test timedwait(() -> istaskdone(lock_task) && istaskdone(t3), 10.0) === :ok
    @test fetch(lock_task) == :locked
    @test started(algo) == [1, :lock, 3]

    # Calls wait while the lock is held
    release = Base.Event()
    entered = Base.Event()
    holder = @async lock(algo) do
      notify(entered)
      wait(release)
    end
    @test timedwait(() -> entered.set, 10.0) === :ok
    @test !isready(algo)
    t4 = queue_call(() -> reconstruct(algo, 4))
    @test !istaskdone(t4)
    notify(release)
    @test wait_until(() -> istaskdone(t4))
    @test fetch(t4) == 4
    @test isready(algo)

    # A throwing function passes the turn on
    @test_throws RunTestError lock(() -> throw(RunTestError(:lock)), algo)
    @test isready(algo)
    status, result = run_with_timeout(() -> reconstruct(algo, 5))
    @test status === :ok
    @test result == 5
  end

  @testset "Calling perform directly takes no turn" begin
    algo = RunGatedAlgo()
    t1, gate = start_blocked(algo)
    status, result = run_with_timeout(() -> AIR.perform(algo, :direct); timeout = 5.0)
    @test status === :ok
    @test result == :direct
    notify(gate)
    @test wait_until(() -> istaskdone(t1))
  end

  @testset "Online use" begin
    algo = RunCountingAlgo()
    results = Int[]
    running = nothing
    for frame in 1:200
      if isready(algo)
        running === nothing || push!(results, fetch(running))
        running = Threads.@spawn reconstruct(algo, frame)
      end
      yield()
    end
    running === nothing || push!(results, fetch(running))
    @test !isempty(results)
    @test issorted(results)
    @test allunique(results)
  end
end

# Nesting
@reconstruction struct RunInnerAlgo <: AbstractTestBase
  factor::Int = 2
end
AIR.perform(algo::RunInnerAlgo, x) = algo.factor * x

@reconstruction struct RunOuterAlgo{I} <: AbstractTestBase
  inner::I
end
AIR.perform(algo::RunOuterAlgo, x) = reconstruct(algo.inner, x) + 1

@reconstruction struct RunSpawningOuterAlgo{I} <: AbstractTestBase
  inner::I
end
AIR.perform(algo::RunSpawningOuterAlgo, x) = fetch(Threads.@spawn reconstruct(algo.inner, x)) + 1

@reconstruction struct RunTwoLevelAlgo{I} <: AbstractTestBase
  middle::I
end
AIR.perform(algo::RunTwoLevelAlgo, x) = reconstruct(algo.middle, x) * 10

@reconstruction struct RunSelfCallingAlgo <: AbstractTestBase
  mode::Symbol = :reconstruct
end
function AIR.perform(algo::RunSelfCallingAlgo, x)
  if algo.mode === :reconstruct
    return reconstruct(algo, x)
  elseif algo.mode === :lock
    return lock(() -> x, algo)
  elseif algo.mode === :spawn
    return fetch(Threads.@spawn reconstruct(algo, x))
  end
  return x
end

# Calls `reconstruct` on itself through a nested algorithm that holds it
@reconstruction mutable struct RunCycleAlgo <: AbstractTestBase
  other::Any = nothing
end
AIR.perform(algo::RunCycleAlgo, x) = algo.other === nothing ? x : reconstruct(algo.other, x)

@testset "Nesting" begin

  @testset "Nested algorithms run at once" begin
    inner = RunInnerAlgo()
    outer = RunOuterAlgo(inner = inner)
    status, result = run_with_timeout(() -> reconstruct(outer, 3))
    @test status === :ok
    @test result == 7
    @test isready(inner)
    @test isready(outer)

    # Two levels
    status, result = run_with_timeout(() -> reconstruct(RunTwoLevelAlgo(middle = outer), 3))
    @test status === :ok
    @test result == 70
  end

  @testset "Nested calls take a turn of the inner algorithm" begin
    inner = RunInnerAlgo()
    outer = RunOuterAlgo(inner = inner)
    spawning = RunSpawningOuterAlgo(inner = inner)
    release = Base.Event()
    entered = Base.Event()
    holder = @async lock(inner) do
      notify(entered)
      wait(release)
    end
    @test timedwait(() -> entered.set, 10.0) === :ok
    @test !isready(inner)

    # The nested calls wait while another task holds the inner algorithm
    t_outer = @async reconstruct(outer, 3)
    settle()
    t_spawning = @async reconstruct(spawning, 3)
    settle()
    sleep(0.1)
    @test !istaskdone(t_outer)
    @test !istaskdone(t_spawning)
    @test !isready(outer)
    @test !isready(spawning)

    # and proceed once it is released
    notify(release)
    @test timedwait(() -> istaskdone(t_outer) && istaskdone(t_spawning), 10.0) === :ok
    @test fetch(t_outer) == 7
    @test fetch(t_spawning) == 7
    @test istaskdone(holder)
    @test isready(inner)
    @test isready(outer)
    @test reconstruct(inner, 3) == 6
  end

  @testset "Reentrant calls throw instead of deadlocking" begin
    for mode in (:reconstruct, :lock, :spawn)
      algo = RunSelfCallingAlgo(mode = mode)
      status, err = run_with_timeout(() -> reconstruct(algo, 1); timeout = 10.0)
      @test status === :error
      @test root_exception(err) isa ArgumentError
      @test wait_until(() -> isready(algo))
      # The algorithm keeps working
      @test lock(() -> :ok, algo) == :ok
    end

    # The outer algorithm of the chain, called from the inner one
    @reconstruction struct RunBackCallingInner <: AbstractTestBase
      outer::Base.RefValue{Any} = Ref{Any}(nothing)
    end
    AIR.perform(algo::RunBackCallingInner, x) = reconstruct(algo.outer[], x)
    inner = RunBackCallingInner()
    outer = RunOuterAlgo(inner = inner)
    inner.outer[] = outer
    status, err = run_with_timeout(() -> reconstruct(outer, 1); timeout = 10.0)
    @test status === :error
    @test err isa ArgumentError
    @test wait_until(() -> isready(outer) && isready(inner))

    # Through another algorithm
    a = RunCycleAlgo()
    b = RunCycleAlgo(other = a)
    a.other = b
    status, err = run_with_timeout(() -> reconstruct(a, 1); timeout = 10.0)
    @test status === :error
    @test err isa ArgumentError
    @test wait_until(() -> isready(a) && isready(b))
    a.other = nothing
    @test reconstruct(b, 1) == 1

    # reconstruct inside lock(f, algo) of the same algorithm
    algo = RunInnerAlgo()
    status, err = run_with_timeout(() -> lock(() -> reconstruct(algo, 1), algo); timeout = 10.0)
    @test status === :error
    @test err isa ArgumentError
    status, err = run_with_timeout(() -> lock(() -> lock(() -> 1, algo), algo); timeout = 10.0)
    @test status === :error
    @test err isa ArgumentError
    @test wait_until(() -> isready(algo))
    @test reconstruct(algo, 1) == 2
  end
end
