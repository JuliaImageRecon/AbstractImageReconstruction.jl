using Base.Iterators: product, zip

export PlanSweep, @plan_sweep
"""
    PlanSweep{T}

A parameter sweep specification that iterates over values for a specific field of a `RecoPlan`.

Each `PlanSweep` targets one concrete `RecoPlan` and modifies one of its fields with different values.
The parameter type `T` corresponds to the type of values in the sweep.

# Fields
- `plan::RecoPlan`: The base configuration template
- `field::Symbol`: The field to vary
- `values::Vector{T}`: The values to iterate over

# Example
```julia
base = RecoPlan(...)

sweep = PlanSweep(base, :iterations, [1, 5, 10])
for plan in sweep
  algo = build(plan)
  # ... use algorithm
end

# Multi-parameter grid via product
sweep1 = PlanSweep(base, :iterations, [1, 2])
sweep2 = PlanSweep(base, :reg, [0.001, 0.01])

for plan in Iterators.product(sweep1, sweep2)
  algo = build(plan)
end
```
"""
struct PlanSweep{T, P}
  plan::RecoPlan{P}
  field::Symbol
  values::Vector{T}
  function PlanSweep(plan::RecoPlan{P}, field::Symbol, values::Vector{T}) where {T,P}
    planproperty(plan, field)
    if !all(v -> acceptsvalue(plan, field, v), values)
      throw(ArgumentError("Field $field sweeps over values with an invalid type"))
    end
    return new{T, P}(plan, field, values)
  end
end
PlanSweep(plan::RecoPlan, field::Symbol, values) = PlanSweep(plan, field, collect(values))

# Sweeps of one root plan, combined as a product or in parallel
struct ProdSweep
  sweeps::Vector{PlanSweep}
end
struct ZipSweep
  sweeps::Vector{PlanSweep}
end
const AnySweep = Union{PlanSweep, ProdSweep, ZipSweep}

Base.summary(ps::PlanSweep) = "PlanSweep($(typeof(root(ps.plan))), field=$(ps.field), nvalues=$(length(ps)))"
Base.summary(ps::ProdSweep) = "ProdSweep($(length(ps.sweeps)) sweeps, total_combinations=$(length(ps)))"
Base.summary(zs::ZipSweep) = "ZipSweep($(length(zs.sweeps)) sweeps, length=$(length(zs)))"
Base.show(io::IO, sweep::AnySweep) = print(io, summary(sweep))
function Base.show(io::IO, ::MIME"text/plain", ps::PlanSweep)
  println(io, summary(ps))
  # Show a small preview of values
  vals = length(ps) <= 5 ? ps.values : vcat(ps.values[1:5], ["..."])
  print(io, "  values = ")
  show(io, vals)
end
function Base.show(io::IO, ::MIME"text/plain", sweep::Union{ProdSweep, ZipSweep})
  println(io, summary(sweep))
  for (i, s) in enumerate(sweep.sweeps)
    println(io, "  [$i] ", summary(s))
  end
end

Base.length(sweep::PlanSweep) = length(sweep.values)
Base.length(sweep::ProdSweep) = prod(length, sweep.sweeps)
Base.length(sweep::ZipSweep) = length(sweep.sweeps[1])

Base.eltype(sweep::PlanSweep) = typeof(root(sweep.plan))
Base.eltype(sweep::Union{ProdSweep, ZipSweep}) = eltype(first(sweep.sweeps))

Base.firstindex(sweep::AnySweep) = 1
Base.lastindex(sweep::AnySweep) = length(sweep)
Base.iterate(sweep::AnySweep, i::Int = 1) = i > length(sweep) ? nothing : (sweep[i], i + 1)

# The sweeps and the indices of their values in the `i`th combination
entries(sweep::PlanSweep, i::Int) = ((sweep, i),)
entries(sweep::ProdSweep, i::Int) = zip(sweep.sweeps, Tuple(CartesianIndices(Tuple(length.(sweep.sweeps)))[i]))
entries(sweep::ZipSweep, i::Int) = ((s, i) for s in sweep.sweeps)

# The fields and values of the `i`th combination: a pair for a `PlanSweep`, a tuple of pairs otherwise
function (sweep::AnySweep)(i::Int)
  1 <= i <= length(sweep) || throw(BoundsError(sweep, i))
  pairs = Tuple(s.field => s.values[j] for (s, j) in entries(sweep, i))
  return sweep isa PlanSweep ? only(pairs) : pairs
end

# A copy of the root plan with the values of the `i`th combination
function Base.getindex(sweep::AnySweep, i::Int)
  1 <= i <= length(sweep) || throw(BoundsError(sweep, i))
  combination = entries(sweep, i)
  p = copy(root(first(first(combination)).plan))
  for (s, j) in combination
    steps = pathsteps(s.plan)
    sub = isempty(steps) ? p : last(walkpath(p, steps))
    setproperty!(sub, s.field, s.values[j])
  end
  return p
end

"""
    @plan_sweep plan.reco.iterations = [1, 10, 15]

Create a PlanSweep using an assignment syntax
"""
macro plan_sweep(ex)
  if !(Meta.isexpr(ex, :(=)) && Meta.isexpr(ex.args[1], :.))
    throw(ArgumentError("@plan_sweep expects `plan.field = values`, got `$ex`"))
  end
  (plan, field), values = ex.args[1].args, ex.args[2]
  return :(PlanSweep($(esc(plan)), $(esc(field)), $(esc(values))))
end

# Sweeps of a product or zip must share the root plan and differ in their plan or field
function checksweeps(sweeps, what)
  if length(unique([root(sweep.plan) for sweep in sweeps])) != 1
    throw(ArgumentError("Sweeps don't all share the same root"))
  end
  seen = Set{Tuple{RecoPlan, Symbol}}()
  for sweep in sweeps
    key = (sweep.plan, sweep.field)
    if key in seen
      throw(ArgumentError("Duplicate sweep: plan $(typeof(sweep.plan)) with field $(sweep.field) already in $what"))
    end
    push!(seen, key)
  end
end

"""
    Iterators.product(sweeps::PlanSweep...)

Create a product of `PlanSweeps` that iterates over the Cartesian product of multiple `PlanSweep` objects.
Each sweep must target a different field of the same root plan. The iteration yields all
combinations of sweep values in a grid-like fashion.

# Example
```julia
iter = Iterators.product(
  @plan_sweep(plan.reco.iterations = [1, 10, 100]),
  @plan_sweep(plan.reco.solver = [CGNR, Kaczmarz])
)
for p in iter
  algo = build(p)
  # Runs 6 combinations: (1,CGNR), (10,CGNR), (100,CGNR), (1,Kaczmarz), (10,Kaczmarz), (100,Kaczmarz)
end
```

Throws
- ArgumentError if sweeps don't share the same root plan
- ArgumentError if duplicate sweeps target the same plan-field combination
"""
function Iterators.product(sweeps::PlanSweep...)
  checksweeps(sweeps, "product")
  return ProdSweep(collect(sweeps))
end

"""
    Iterators.zip(sweeps::PlanSweep...)

Create a zipped `PlanSweep` that iterates over multiple `PlanSweep` objects in parallel.
Each sweep must have the same length and must target different fields of the same root plan.
The iteration yields plans where all sweeps are applied simultaneously.

# Example
```julia
iter = Iterators.zip(
  @plan_sweep(plan.reco.iterations = [1, 10, 100]),
  @plan_sweep(plan.reco.solver = [CGNR, Kaczmarz, FISTA])
)
for p in iter
  algo = build(p)
  # Runs 3 combinations: (1,CGNR), (10,Kaczmarz), (100,FISTA)
end
```

# Throws
- ArgumentError if sweeps don't share the same root plan
- ArgumentError if sweeps have different lengths
- ArgumentError if duplicate sweeps target the same plan-field combination
"""
function Iterators.zip(sweeps::PlanSweep...)
  checksweeps(sweeps, "zip")
  length(unique(length.(sweeps))) > 1 && throw(ArgumentError("All PlanSweeps must have same length for zip"))
  return ZipSweep(collect(sweeps))
end
