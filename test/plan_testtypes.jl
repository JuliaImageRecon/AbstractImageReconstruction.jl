# Types and helpers shared by the plan test files (plan_states.jl, plan_links.jl, plan_paths.jl, plan_keywords.jl)

@parameter struct PtPre <: AbstractTestParameters
  "Frames used for the reconstruction"
  frames::Vector{Int64} = Int64[]
  numAverages::Int64 = 1
end

@parameter struct PtSolver <: AbstractTestParameters
  "Number of iterations of the solver"
  iterations::Int64 = 10
  reg::Float64 = 0.1
end

@parameter struct PtFilter <: AbstractTestParameters
  angles::Vector{Float64}
  filter::Union{Nothing, Vector{Float64}} = nothing
end

@parameter struct PtSteps <: AbstractTestParameters
  steps::Vector{AbstractTestParameters} = AbstractTestParameters[]
  label::String = "steps"
end

@parameter struct PtPair <: AbstractTestParameters
  first::AbstractTestParameters
  second::AbstractTestParameters
end

@parameter struct PtLabelString <: AbstractTestParameters
  label::String = "a"
end

@parameter struct PtLabelInt <: AbstractTestParameters
  label::Int64 = 0
end

@parameter struct PtOptions <: AbstractTestParameters
  opts::NamedTuple = (;)
  iterations::Int64 = 1
end

@chain struct PtChain <: AbstractTestParameters
  "Preprocessing of the chain"
  pre::PtPre
  solver::PtSolver
end

@reconstruction struct PtAlgo{P <: AbstractTestParameters, S <: AbstractTestParameters} <: AbstractTestBase
  "Preprocessing parameters"
  pre::P
  solver::S
  "Scaling of the result"
  scale::Float64 = 1.0
end
AIR.perform(algo::PtAlgo, x) = algo.scale * x

@reconstruction struct PtTwoStep{A, B} <: AbstractTestBase
  first::A
  second::B
  scale::Float64 = 1.0
end
AIR.perform(algo::PtTwoStep, x) = algo.scale * reconstruct(algo.second, reconstruct(algo.first, x))

# Link functions with a name
pt_count(frames) = length(frames)
pt_countf(frames) = Float64(length(frames))
pt_product(frames, averages) = Float64(length(frames) * averages)
pt_string(frames) = "frames: $(length(frames))"
pt_throws(frames) = error("pt_throws always fails")
pt_limited(frames) = length(frames) > 3 ? error("pt_limited fails for more than 3 frames") : Float64(length(frames))
pt_limited_string(frames) = length(frames) > 3 ? "many" : Float64(length(frames))
pt_double(x) = 2x
pt_identity(x) = x

pt_algo(; frames = collect(1:3), iterations = 2, scale = 2.0) =
  PtAlgo(pre = PtPre(frames = frames), solver = PtSolver(iterations = iterations), scale = scale)
pt_plan(; kwargs...) = toPlan(pt_algo(; kwargs...))
pt_twostep() = toPlan(PtTwoStep(first = pt_algo(), second = pt_algo(frames = [1], iterations = 5, scale = 0.5)))

"""
    caught(f)

Call `f()` and return the exception it throws, or `nothing`.
"""
function caught(f)
  try
    f()
  catch err
    return err
  end
  return nothing
end

errtext(err) = sprint(showerror, err)
# Whether the names of a `PlanError` contain `name`, compared as strings
hasname(err, name) = any(n -> string(n) == string(name), err.names)

plantext(plan; color = false) = sprint(show, MIME"text/plain"(), plan; context = :color => color)
# The first printed line of a plan that names the property `name`
function propline(text, name)
  lines = filter(l -> occursin(Regex("\\b$(name)\\b"), l), split(text, '\n'))
  return isempty(lines) ? "" : String(first(lines))
end

@parameter struct PtHolder <: AbstractTestParameters
  first::Any = nothing
end

# Types for collected errors
@parameter struct PtChecked <: AbstractTestParameters
  size::Any = (1, 1)
  fov::Any = nothing
  spacing::Any = nothing
  @validate begin
    @assert all(>(0), size) "size must be positive"
    isnothing(fov) || isnothing(spacing) || throw(ArgumentError("give either fov or spacing"))
    n = length(size)
    @assert isnothing(fov) || length(fov) == n "fov needs a length per axis"
  end
end
@parameter struct PtCustomChecked <: AbstractTestParameters
  iterations::Int = 1
end
AbstractImageReconstruction.validate!(p::PtCustomChecked) =
  p.iterations > 0 ? p : throw(PlanError("iterations", "must be positive"))
const PT_STATES = Ref(0)
@reconstruction struct PtCheckedAlgo <: AbstractTestBase
  steps::Vector{Any} = []
  inner::Any = nothing
  grid::Any = nothing
  required::Int
  @state count::Int
end
AbstractImageReconstruction.initstate(::Type{<:PtCheckedAlgo}, fields) = (; count = PT_STATES[] += 1)
