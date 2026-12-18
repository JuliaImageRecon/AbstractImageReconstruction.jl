export foo
foo(val) = length(val) % 2 == 0 ? 15 : 10

@parameter struct LinkPreParams <: AbstractTestParameters
  frames::Vector{Int64} = Int64[]
  numAverages::Int64 = 1
end

@parameter struct LinkRecoParams <: AbstractTestParameters
  iterations::Int64 = 10
end

@reconstruction struct LinkAlgo{P, R} <: AbstractTestBase
  pre::P
  reco::R
  scale::Float64 = 1.0
end

@testset "LinkedProperty" begin

  @testset "Observable" begin
    plan = RecoPlan(LinkAlgo; pre = RecoPlan(LinkPreParams), reco = RecoPlan(LinkRecoParams))

    avg_obs = plan.pre[:numAverages]
    frame_obs = plan.pre[:frames]
    @test isempty(avg_obs.listeners)
    @test isempty(frame_obs.listeners)

    # Connect frames -> averages
    list = LinkedPropertyListener((val) -> length(val), plan.pre, :numAverages, plan.pre, :frames)
    @test !isempty(avg_obs.listeners)
    @test !isempty(frame_obs.listeners)

    # Call function
    @test ismissing(plan.pre.numAverages)
    plan.pre.frames = collect(1:5)
    @test plan.pre.numAverages == length(plan.pre.frames)

    # Deactivate when user supplies parameter
    plan.pre.numAverages = 50
    plan.pre.frames = collect(1:1)
    @test plan.pre.numAverages == 50
  end

  @testset "Algorithm field as target" begin
    plan = RecoPlan(LinkAlgo; pre = RecoPlan(LinkPreParams), reco = RecoPlan(LinkRecoParams))
    list = LinkedPropertyListener((val) -> Float64(length(val)), plan, :scale, plan.pre, :frames)
    @test ismissing(plan.scale)
    plan.pre.frames = collect(1:4)
    @test plan.scale == 4.0
    plan.scale = 0.5
    plan.pre.frames = collect(1:2)
    @test plan.scale == 0.5
  end

  @testset "Serialization" begin
    plan = RecoPlan(LinkAlgo; pre = RecoPlan(LinkPreParams), reco = RecoPlan(LinkRecoParams))

    # Connect across parameters
    list = LinkedPropertyListener(foo, plan.reco, :iterations, plan.pre, :frames)
    io = IOBuffer()
    savePlan(io, plan)
    seekstart(io)
    plan_copy = loadPlan(io, [Main, AbstractImageReconstruction])

    # Call function
    @test ismissing(plan.pre.numAverages)

    plan_copy.pre.frames = collect(1:5)
    @test plan_copy.reco.iterations == foo(plan_copy.pre.frames)

    # Deactivate when user supplies parameter
    plan_copy.reco.iterations = -1
    plan_copy.pre.frames = collect(1:2)
    @test plan_copy.reco.iterations == -1
  end

  @testset "Serialization with algorithm field as target" begin
    plan = RecoPlan(LinkAlgo; pre = RecoPlan(LinkPreParams), reco = RecoPlan(LinkRecoParams))
    list = LinkedPropertyListener(foo, plan, :scale, plan.pre, :frames)
    io = IOBuffer()
    savePlan(io, plan)
    seekstart(io)
    plan_copy = loadPlan(io, [Main, AbstractImageReconstruction])
    plan_copy.pre.frames = collect(1:5)
    @test plan_copy.scale == foo(plan_copy.pre.frames)
  end
end
