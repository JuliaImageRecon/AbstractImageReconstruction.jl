struct NotSpecified end
const notspecified = NotSpecified()

struct FieldSpec
  isconst::Bool
  isatomic::Bool
  name::Symbol
  type::Any # something or notspecified
  default::Any # something or notspecified
  doc::Any # docstring expression or nothing
  isstate::Bool # marked with `@state`
end

# Specification of the field `ex` with the docstring `doc`, or `nothing` if `ex` is no field
function FieldSpec(ex, doc; isstate = false)
  isconst, isatomic, type, default = false, false, notspecified, notspecified
  if Meta.isexpr(ex, :macrocall) && ex.args[1] == Symbol("@atomic")
    isatomic = true
    ex = ex.args[3]
  end
  if Meta.isexpr(ex, :const)
    isconst = true
    ex = ex.args[1]
  end
  if Meta.isexpr(ex, :(=))
    default = ex.args[2]
    ex = ex.args[1]
  end
  if ex isa Symbol
    name = ex
  elseif Meta.isexpr(ex, :(::))
    name, type = ex.args
  else
    return nothing
  end
  name = Meta.isexpr(name, :escape) ? name.args[1] : name
  return FieldSpec(isconst, isatomic, name, type, default, doc, isstate)
end

function expr(spec::FieldSpec)
  field = spec.type === notspecified ? spec.name : :($(spec.name)::$(spec.type))
  if spec.isconst
    return Expr(:const, field)
  elseif spec.isatomic
    return :(@atomic($field))
  else
    return field
  end
end

function kw(spec::FieldSpec)
  return spec.default === notspecified ? spec.name : Expr(:kw, spec.name, spec.default)
end

isdocstring(item) = item isa String || Meta.isexpr(item, :string)

"""
    StructSpec

Internal specification of a struct defined with `@parameter`, `@chain` or `@reconstruction`.
"""
struct StructSpec
  name::Symbol
  type_params::Vector{Any}
  abstract_base::Any
  ismutable::Bool
  fields::Vector{FieldSpec}
  validate_body::Union{Expr, Nothing}
end

function _full_type_expr(name::Symbol, type_params)
  isempty(type_params) ? :($name) : :($name{$(type_params...)})
end

function parse_struct_spec(macroname::String, struct_expr, root::Type)
  if !Meta.isexpr(struct_expr, :struct)
    throw(ArgumentError("$macroname must be applied to a struct definition"))
  end
  ismutable = struct_expr.args[1]
  head = struct_expr.args[2]
  body = struct_expr.args[3]

  # Head: Name{...} or Name{...} <: Base
  if Meta.isexpr(head, :<:)
    type_head = head.args[1]
    abstract_base = head.args[2]
  else
    type_head = head
    abstract_base = root
  end

  if Meta.isexpr(type_head, :curly)
    name = Symbol(type_head.args[1])
    type_params = Any[type_head.args[2:end]...]
  else
    name = Symbol(type_head)
    type_params = Any[]
  end

  fields = FieldSpec[]
  validate_body = nothing
  doc = nothing
  for item in body.args
    item isa LineNumberNode && continue
    if isdocstring(item)
      doc = item
    elseif Meta.isexpr(item, :macrocall) && item.args[1] == Symbol("@validate")
      validate_body = item.args[3]
    elseif Meta.isexpr(item, :macrocall) && item.args[1] == Symbol("@state")
      push!(fields, statefield(macroname, name, item.args[3], doc))
      doc = nothing
    elseif Meta.isexpr(item, :macrocall) && item.args[1] != Symbol("@atomic")
      @warn "Unexpected macro call $(item.args[1]) in $macroname struct $name"
    elseif item isa Symbol || item isa Expr
      field = FieldSpec(item, doc)
      if !isnothing(field)
        push!(fields, field)
      end
      doc = nothing
    end
  end

  return StructSpec(name, type_params, abstract_base, ismutable, fields, validate_body)
end

function statefield(macroname, name, ex, doc)
  if macroname != "@reconstruction"
    throw(ArgumentError("`@state` marks fields of @reconstruction structs, not of $macroname struct $name"))
  end
  field = FieldSpec(ex, doc; isstate = true)
  if isnothing(field)
    throw(ArgumentError("`@state` in @reconstruction struct $name expects a field, `@state name::T [= default]`, " *
                        "got `$ex`"))
  end
  return field
end

# Resolve the name of a supertype expression in `mod` if possible
function resolve_base(mod::Module, base)
  base isa Type && return base
  head = Meta.isexpr(base, :curly) ? base.args[1] : base
  if head isa Symbol || Meta.isexpr(head, :.)
    try
      value = Core.eval(mod, head)
      return value isa Type ? value : nothing
    catch
      return nothing
    end
  end
  return nothing
end

function supertype_error(macroname, name, base, root)
  return ArgumentError("supertype $base of $name given to $macroname is not a subtype of $root")
end

# Check the supertype at macro expansion if it can be resolved, otherwise when the definition runs
function _build_supertype_check(mod::Module, macroname::String, spec::StructSpec, root::Type)
  base = spec.abstract_base
  resolved = resolve_base(mod, base)
  if !isnothing(resolved)
    resolved <: root || throw(supertype_error(macroname, spec.name, base, root))
    return :()
  end
  head = Meta.isexpr(base, :curly) ? base.args[1] : base
  return :(
    $head isa Type && $head <: $root ||
      throw($supertype_error($macroname, $(QuoteNode(spec.name)), $(QuoteNode(base)), $root))
  )
end

function parse_options(macroname::String, options)
  generate_constructor = true
  for option in options
    if Meta.isexpr(option, :(=)) && option.args[1] == :constructor && option.args[2] isa Bool
      generate_constructor = option.args[2]
    else
      throw(ArgumentError("$macroname options are of the form `constructor=true` or `constructor=false`, " *
                          "got `$option`"))
    end
  end
  return generate_constructor
end

function _field_exprs(spec::StructSpec)
  result = Any[]
  for field in spec.fields
    isnothing(field.doc) || push!(result, field.doc)
    push!(result, expr(field))
  end
  return result
end

function _build_struct_definition(spec::StructSpec, extra_fields = Any[])
  full_type_expr = _full_type_expr(spec.name, spec.type_params)
  struct_head = :($full_type_expr <: $(spec.abstract_base))
  body = Expr(:block, _field_exprs(spec)..., extra_fields...)
  struct_def = Expr(:struct, spec.ismutable, struct_head, body)
  # Make docstrings work, based on Base.@kwdef
  return :($Base.@__doc__ $struct_def)
end

# The `@validate` block with every check at its top level in its own `try`, so that all failed checks are collected
function _build_checks(spec::StructSpec)
  failures, err = gensym(:failures), gensym(:err)
  names = Symbol[field.name for field in spec.fields]
  body = spec.validate_body
  statements = map(Meta.isexpr(body, :block) ? body.args : Any[body]) do ex
    condition = checkcondition(ex)
    isnothing(condition) && return ex
    fields = filter(name -> mentions(something(condition), name), names)
    return :(try
      $ex
    catch $err
      $failedcheck!($failures, $fields, $err)
    end)
  end
  return :($runchecks($(Expr(:->, failures, Expr(:block, statements...))), $(spec.name)))
end

# The condition of `@assert condition ...`, `condition || ...` and `condition && ...`, otherwise `nothing`
function checkcondition(ex)
  Meta.isexpr(ex, :macrocall) && ex.args[1] == Symbol("@assert") && return Some(ex.args[3])
  Meta.isexpr(ex, (:||, :&&)) || return nothing
  # `a || b || throw(...)` is `a || (b || throw(...))`
  rest = checkcondition(ex.args[2])
  return Some(isnothing(rest) ? ex.args[1] : Expr(:tuple, ex.args[1], something(rest)))
end

mentions(ex, name::Symbol) = ex === name || (ex isa Expr && any(arg -> mentions(arg, name), ex.args))

function _build_validation_method(spec::StructSpec)
  isnothing(spec.validate_body) && return :()
  # Pre-bind fields: field = params.field
  prelude = [:($(field.name) = params.$(field.name)) for field in spec.fields]
  return :(
    function $AbstractImageReconstruction.validate!(params::$(spec.name))
      $(prelude...)
      $(_build_checks(spec))
      return params
    end
  )
end

# The value of a field for the positional constructor. That of a type with type parameters does not convert its arguments,
# so the fields without type parameters are converted here.
function _build_fieldvalue(spec::StructSpec, field::FieldSpec)
  params = [Meta.isexpr(p, (:<:, :>:)) ? p.args[1] : p for p in spec.type_params]
  if isempty(params) || field.type === notspecified || any(p -> mentions(field.type, p), params)
    return field.name
  end
  return :($Base.convert($(field.type), $(field.name)))
end

# With `prevalidate`, the `@validate` block checks the fields before construction instead of `validate!` after it, so
# that an algorithm does not compute its state from invalid fields
function _build_kwarg_constructor(spec::StructSpec; prevalidate::Bool = false)
  fields = filter(field -> !field.isstate, spec.fields)
  # A constructor without keywords would overwrite the positional one
  isempty(fields) && return :()
  kwargs = [kw(field) for field in fields]
  names = [field.name for field in fields]
  values = [_build_fieldvalue(spec, field) for field in fields]
  if prevalidate && !isnothing(spec.validate_body)
    bindings = Expr(:block, (:($name = $name) for name in names)...)
    before, after = Expr(:let, bindings, _build_checks(spec)), :()
  else
    before, after = :(), :($AbstractImageReconstruction.validate!(_value))
  end
  return :(
    function $(spec.name)(; $(kwargs...))
      $before
      _value = $(spec.name)($(values...))
      $after
      return _value
    end
  )
end

# Text of a default as written in the definition
function expressiontext(ex)
  ex isa Expr && return string(Base.remove_linenums!(copy(ex)))
  ex isa Union{Symbol, QuoteNode} && return string(ex)
  return repr(ex)
end

# Record the defaults of the fields for printing plans, see `fielddefaults`
function _build_fielddefaults(spec::StructSpec)
  entries = [Expr(:kw, field.name, expressiontext(field.default)) for field in spec.fields if field.default !== notspecified]
  value = isempty(entries) ? :(NamedTuple()) : Expr(:tuple, Expr(:parameters, entries...))
  return :($AbstractImageReconstruction.fielddefaults(::Type{<:$(spec.name)}) = $value)
end

# Record the docstrings of the fields, see `fielddoc`
function _build_fielddocs(spec::StructSpec)
  entries = [Expr(:kw, field.name, field.doc) for field in spec.fields if !isnothing(field.doc)]
  isempty(entries) && return :()
  return :($AbstractImageReconstruction.fielddocs(::Type{<:$(spec.name)}) = $(Expr(:tuple, Expr(:parameters, entries...))))
end

function _warn_defaults(spec::StructSpec)
  fields_with_defaults = [field.name for field in spec.fields if field.default !== notspecified && !field.isstate]
  if !isempty(fields_with_defaults)
    @warn "Fields with default values ($fields_with_defaults) are not available as keyword arguments " *
          "when constructor=false. Handle defaults in your custom constructor."
  end
end

function define_parameter(mod::Module, macroname::String, spec::StructSpec; generate_constructor::Bool = true)
  generate_constructor || _warn_defaults(spec)
  return quote
    $(_build_supertype_check(mod, macroname, spec, AbstractImageReconstructionParameters))
    $(_build_struct_definition(spec))
    $(generate_constructor ? _build_kwarg_constructor(spec) : :())
    $(generate_constructor ? _build_fielddefaults(spec) : :())
    $(_build_validation_method(spec))
    $(_build_fielddocs(spec))
  end
end

export @parameter
"""
    @parameter [constructor={true,false}] (mutable) struct Name{...} <: AbstractImageReconstructionParameters
      "Optional field docstring"
      field1::Type1 [= default1]
      field2::Type2 [= default2]
      ...
      @validate begin
        @assert field1 >= ... "message"
        ...
      end
    end

Define a parameter struct for image reconstruction algorithms.

The `@parameter` macro generates:
- A struct with the specified fields
- A keyword constructor for easy instantiation: `Name(field1=val1, field2=val2)` with (optional) validation
- A `validate!` function for parameter validation (if `@validate` is used)
- Records of the defaults and docstrings of the fields, which printing a plan and [`fielddoc`](@ref) show (defaults
  only with the generated constructor, see [`fielddefaults`](@ref AbstractImageReconstruction.fielddefaults))

A given supertype must be a subtype of `AbstractImageReconstructionParameters`.

# Configuration options

- `constructor=true` (default) - Auto-generate a keyword constructor
- `constructor=false` - No keyword constructor generated (write custom constructor)
- **Note**: When using `constructor=false` with fields that have default values (e.g., `field::Int = 10`), those
  defaults are not available as keyword arguments. Handle defaults in your custom constructor.
- **Note**: When using `constructor=false` with `@validate`, you must manually call `validate!` in your custom
  constructor.

# Syntax

## Required
- `field::Type` - Required field with type annotation
- `field::Type = default` - Optional field with default value

## Optional validation
- `@validate` - Block of validation assertions

# Examples

```julia
# Simple parameter with validation
@parameter struct MyParameters <: AbstractImageReconstructionParameters
  iterations::Int = 10
  tolerance::Float64 = 1e-6
  @validate begin
    @assert iterations > 0 "iterations must be positive"
    @assert tolerance > 0 "tolerance must be positive"
  end
end

# Parameter without auto-generated constructor
@parameter constructor=false struct CustomParams
  field::Int
  @validate begin
    @assert field > 0 "field must be positive"
  end
end

function CustomParams(;field::Int)
  params = CustomParams(field)
  validate!(params)  # Must call manually when constructor=false
  return params
end
```
"""
macro parameter(ex...)
  isempty(ex) && throw(ArgumentError("@parameter requires a struct definition"))
  generate_constructor = parse_options("@parameter", ex[1:end-1])
  spec = parse_struct_spec("@parameter", ex[end], AbstractImageReconstructionParameters)
  return esc(define_parameter(__module__, "@parameter", spec; generate_constructor))
end

function define_chain(mod::Module, spec::StructSpec; generate_constructor::Bool = true)
  isempty(spec.fields) && throw(ArgumentError("@chain struct $(spec.name) needs at least one step"))
  definition = define_parameter(mod, "@chain", spec; generate_constructor)

  steps = [:(result = param.$(field.name)(algo, result)) for field in spec.fields[2:end]]
  first_step = first(spec.fields).name
  chain_method = :(
    function (param::$(spec.name))(algo::$AbstractImageReconstructionAlgorithm, inputs...)
      result = param.$first_step(algo, inputs...)
      $(steps...)
      return result
    end
  )
  chain_method_pure = :(
    function (param::$(spec.name))(algo::Type{<:$AbstractImageReconstructionAlgorithm}, inputs...)
      result = param.$first_step(algo, inputs...)
      $(steps...)
      return result
    end
  )

  return quote
    $definition
    $chain_method
    $chain_method_pure
  end
end

export @chain
"""
    @chain [constructor={true,false}] struct Name{...} <: AbstractImageReconstructionParameters
      step1::P1 [= default1]
      step2::P2 [= default2]
      ...
      @validate @assert condition "message"
    end

Define a composite parameter type that chains multiple processing steps.

The `@chain` macro generates:
- A struct with the specified field parameters
- A keyword constructor for easy instantiation
- A `validate!` function (if `@validate` is used)
- Call methods that chain the step parameters sequentially
- Records of the defaults and docstrings of the fields, as `@parameter` does

When called, the composite parameter executes each step in order:
```julia
result = params.step1(algo, inputs...)
result = params.step2(algo, result)
...
return result
```

A given supertype must be a subtype of `AbstractImageReconstructionParameters`.

# Configuration options

- `constructor=true` (default) - Auto-generate a keyword constructor
- `constructor=false` - No keyword constructor generated (write custom constructor)
- **Note**: When using `constructor=false` with fields that have default values (e.g., `step::Params = Params()`),
  those defaults are not available as keyword arguments. Handle defaults in your custom constructor.
- **Note**: When using `constructor=false` with `@validate`, you must manually call `validate!` in your custom
  constructor.

# Syntax

## Required
- `step1::P1` - First processing step parameter type
- `step2::P2` - Second processing step parameter type
- Each field should be a parameter type that implements `(param::P)(algo, inputs...)`

## Optional
- `@validate` - Block of validation assertions

# Examples

```julia
# Chain preprocessing and reconstruction steps
@chain struct CompositeParameters <: AbstractImageReconstructionParameters
  pre::RadonPreprocessingParameters
  reco::RadonBackprojectionParameters
end

# Chain without auto-generated constructor
@chain constructor=false struct CustomChain <: AbstractImageReconstructionParameters
  step1::StepParams
  @validate begin
    @assert step1.value >= 0 "step value must be non-negative"
  end
end

function CustomChain(;step1::StepParams)
  chain = CustomChain(step1)
  validate!(chain)  # Must call manually when constructor=false
  return chain
end
```
"""
macro chain(ex...)
  isempty(ex) && throw(ArgumentError("@chain requires a struct definition"))
  generate_constructor = parse_options("@chain", ex[1:end-1])
  spec = parse_struct_spec("@chain", ex[end], AbstractImageReconstructionParameters)
  return esc(define_chain(__module__, spec; generate_constructor))
end

function define_algorithm(mod::Module, spec::StructSpec; generate_constructor::Bool = true)
  generate_constructor || _warn_defaults(spec)
  for field in spec.fields
    if field.name == :_internals
      throw(ArgumentError("field name `_internals` of @reconstruction struct $(spec.name) is reserved"))
    end
  end
  internals_field = spec.ismutable ? Expr(:const, :(_internals::$AlgorithmInternals)) :
                                     :(_internals::$AlgorithmInternals)

  constructors = if generate_constructor
    names = [field.name for field in spec.fields if !field.isstate]
    state, internals = gensym("state"), gensym("internals")
    values = map(spec.fields) do field
      field.isstate || return field.name
      default = field.default === notspecified ?
        :($AbstractImageReconstruction.missingstate($(spec.name), $(QuoteNode(field.name)))) : field.default
      return :(haskey($state, $(QuoteNode(field.name))) ? $state.$(field.name) : $default)
    end
    quote
      function $(spec.name)($(names...))
        $internals = $AlgorithmInternals()
        $state = $AbstractImageReconstruction.constructstate($(spec.name), (; $(names...)), $internals)
        return $(spec.name)($(values...), $internals)
      end
      $(_build_kwarg_constructor(spec; prevalidate = true))
      $(_build_fielddefaults(spec))
    end
  else
    :()
  end

  states = Tuple(field.name for field in spec.fields if field.isstate)
  statefields = isempty(states) ? :() : :($AbstractImageReconstruction.statefields(::Type{<:$(spec.name)}) = $states)

  return quote
    $(_build_supertype_check(mod, "@reconstruction", spec, AbstractImageReconstructionAlgorithm))
    $(_build_struct_definition(spec, Any[internals_field]))
    $constructors
    $(_build_validation_method(spec))
    $(_build_fielddocs(spec))
    $AbstractImageReconstruction.internals(algo::$(spec.name)) = getfield(algo, :_internals)
    $statefields
  end
end

export @reconstruction
"""
    @reconstruction [constructor={true, false}] (mutable) struct AlgoName{...} <: AbstractBase
      "Optional field docstring"
      step::StepType
      setting::Type = default
      @state name::Type [= default]
      ...
      @validate begin
        ...
      end
    end

Define a reconstruction algorithm. An algorithm is written like a [`@chain`](@ref) parameter: its fields are its steps
and settings, with any names and types. Its reconstruction is the method
[`perform`](@ref AbstractImageReconstruction.perform), which passes the steps the algorithm type without type
parameters:

```julia
function AbstractImageReconstruction.perform(algo::AlgoName, data)
  measurement = algo.pre(AlgoName, data)
  return algo.solver(AlgoName, measurement)
end
```

Fields marked with [`@state`](@ref) hold data that the algorithm derives from its other fields, usually in
[`initstate`](@ref AbstractImageReconstruction.initstate). They are not properties of plans and `==`, `hash`, `show`
and the cache key of the algorithm ignore them.

The macro generates:
- The struct with one hidden field `_internals::AlgorithmInternals`. Fields starting with `_` are not properties of
  plans.
- A keyword constructor over the visible fields with their defaults and a positional constructor over the visible
  fields. The keyword constructor first runs the `@validate` block on the visible fields, so that invalid fields fail
  before any state is computed; without a `@validate` block it calls `validate!` on the constructed algorithm. Both
  create the internals (see [`AlgorithmInternals`](@ref)), then call
  [`initstate`](@ref AbstractImageReconstruction.initstate) with the stores of the internals in scope, and construct
  the struct from the visible fields, the state and the internals, so that type parameters can come from state values.
  State fields that `initstate` does not return take their defaults.
- `AbstractImageReconstruction.internals(algo)`.
- A `validate!` method (if `@validate` is used), for custom constructors.
- Records of the defaults and docstrings of the fields, which printing a plan and [`fielddoc`](@ref) show (defaults
  only with the generated constructors).

A given supertype must be a subtype of `AbstractImageReconstructionAlgorithm`.

# Configuration options

- `constructor=true` (default) - Generate the keyword and positional constructors
- `constructor=false` - No constructors generated. A custom constructor passes `@reconstruction_internals AlgoName`
  (or `AlgorithmInternals()`) for the hidden field and computes the state itself; cached steps and calls for it run in
  [`withinternals(f, AlgoName, internals)`](@ref AbstractImageReconstruction.withinternals).

# Examples

```julia
@reconstruction struct IterativeReconstruction{Pre, Solver} <: AbstractImageReconstructionAlgorithm
  pre::Pre
  solver::Solver
  iterations::Int = 10
end

# Algorithm with state computed at construction; `W` is inferred from the weights
@reconstruction struct WeightedReconstruction{S, W} <: AbstractImageReconstructionAlgorithm
  solver::S
  "Weights computed from the solver"
  @state weights::W
end
AbstractImageReconstruction.initstate(::Type{<:WeightedReconstruction}, fields) =
  (; weights = computeweights(fields.solver))

# Algorithm with a custom constructor
@reconstruction constructor=false struct ScaledAlgorithm{T <: AbstractFloat} <: AbstractImageReconstructionAlgorithm
  factor::T
end
function ScaledAlgorithm(; factor = 1.0, precision = Float64)
  return ScaledAlgorithm{precision}(precision(factor), @reconstruction_internals ScaledAlgorithm)
end
```
"""
macro reconstruction(ex...)
  isempty(ex) && throw(ArgumentError("@reconstruction requires a struct definition"))
  generate_constructor = parse_options("@reconstruction", ex[1:end-1])
  spec = parse_struct_spec("@reconstruction", ex[end], AbstractImageReconstructionAlgorithm)
  return esc(define_algorithm(__module__, spec; generate_constructor))
end

export @state
"""
    @state name::Type [= default]

Mark a field of a [`@reconstruction`](@ref) struct as state: data the algorithm derives from its other fields. The
generated constructors set the state fields that [`initstate`](@ref AbstractImageReconstruction.initstate) returns and
the others to their defaults, evaluated anew for each construction. A state field without default that `initstate`
does not return is an `ArgumentError` at construction. State fields are not properties of plans, so `RecoPlan`,
`toPlan`, `build`, `savePlan`, `loadPlan`, `setAll!` and paths do not see them.
`==`, `hash`, `show` and the cache key of the algorithm ignore them. A docstring before the field is kept like that of
other fields.

State that needs the inputs of a reconstruction is computed in the run: by a cached step or call in
[`perform`](@ref AbstractImageReconstruction.perform), or written into the state during [`reconstruct`](@ref), since
calls on one algorithm run one at a time. An immutable struct holds such state only in mutable containers, such as a
`Ref` or a `Dict`.

`@state` is only valid inside `@reconstruction`; `@parameter` and `@chain` reject it.
"""
macro state(ex)
  throw(ArgumentError("`@state` marks fields inside a @reconstruction struct definition, got `@state $ex` outside one"))
end

export @reconstruction_internals
"""
    @reconstruction_internals AlgoName

Create the value of the hidden field of an algorithm defined with `@reconstruction constructor=false`, for use in a
custom constructor: `AlgoName(fields..., @reconstruction_internals AlgoName)`. Its store for `:shared` caches is the one
of the enclosing [`withcaches`](@ref), as for the generated constructors.
"""
macro reconstruction_internals(type_name)
  return :($AlgorithmInternals())
end
