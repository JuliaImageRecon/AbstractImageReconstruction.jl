include("../../literate/example/example_include_all.jl") #hide

# # Serialization
# As was shown in the example, a `RecoPlan` `AbstractImageReconstruction` can be used to easily parametrize reconstruction algorithms or provide a template structure. 
# Serializing and deserializing a plan can therefore be used to provide templates of algorithms as well as storing a fully parametrized algorithm to reproduce a reconstruction later on.
# The main goal of serialization is not to store and restore the concrete binary representation of the algorithm, but to store the parameters and the structure of the algorithm.
# Changes to parameters or algorithms internals could thus still be supported by a deserialized plan, as long as the keyword arguments of the constructor are still valid. 

# !!! warning
#     Serialization is intended as a best-effort feature to provide a way to store and load plans.
#     Depending on the Julia version, the reconstruction package in question and the complexity of custom structs used in the parameters, serialization might not work as expected.

# `RecoPlans` support serialization to TOML files using the [TOML.jl](https://docs.julialang.org/en/v1/stdlib/TOML/) standard library and the [StructUtils.jl](https://github.com/JuliaServices/StructUtils.jl) package.
# Let's first create an empty RecoPlan as a template:
pre = RadonPreprocessingParameters(frames = collect(1:3))
back_reco = RadonBackprojectionParameters(; angles, shape)
algo_back = DirectRadonAlgorithm(; pre, reco = back_reco)
plan = toPlan(algo_back)
clear!(plan)

# We can save the plan to a file:

# ```julia
#   savePlan("myplan.toml", plan)
# ```

# Or preview the TOML output:

io = IOBuffer()
savePlan(io, plan)
seekstart(io)
println(String(take!(io)))

# ## Understanding the serialization structure

# Before serialization as a TOML file, the plan is turned into a nested dictionary using `StructUtils.lower`.
# The serialization uses a style-based approach, where different styles can customize how types are serialized:

using AbstractImageReconstruction.StructUtils
style = RecoPlanStyle()
dict = StructUtils.lower(style, plan)

# This dictionary contains metadata (starting with `_`) used during deserialization to recreate the correct types.

# The metadata includes:
# - `_module`: The module where the type is defined
# - `_type`: The type name (for RecoPlan, includes the parametric type)

# ## Customizing serialization with styles

# `AbstractImageReconstruction` provides a default style for RecoPlans and certain default types.
# For custom types, you can override the serialization behavior using custom styles.

# As an example, let's add a new parameter struct for a back projection with a given geometry of
# [CTOperators.jl](https://github.com/JuliaImageRecon/CTOperators.jl). The image has `n × n` voxels in each slice and
# one slice per detector row:
export CustomGeomBackprojectionParameters
@parameter struct CustomGeomBackprojectionParameters{G <: AbstractProjectionGeometry} <: OurRadonReco.AbstractDirectRadonReconstructionParameters
  n::Int64
  geometry::G
end
function (params::CustomGeomBackprojectionParameters)(::Type{<:AbstractDirectRadonAlgorithm}, data::AbstractArray{T, 3}) where {T}
  image = GridGeometry((params.n, params.n, params.geometry.nv); center = (0, 0, 0))
  op = JosephProjector(image, params.geometry)
  return adjoint(op) * data
end

# First we will take a look at the default serialization:
reco = RecoPlan(CustomGeomBackprojectionParameters; n = shape[1],
        geometry = parallel_beam(; angles, nu = size(sinograms, 1), nv = shape[3], du = 1.0))
try
  io = IOBuffer()
  savePlan(io, reco)
  seekstart(io)
  println(String(take!(io)))
catch ex
  @error ex
end

# In this case the default didn't work, because a `ParallelBeam` is not a data type supported by TOML.
# We need to provide a custom serialization for the geometry. This is especially helpful for:
# - Custom types with large amounts of data
# - Types that should store only essential information (e.g., file paths instead of full data)

# ## Creating a custom style

# To customize serialization, we create a custom style and override the `StructUtils.lower` and `StructUtils.lift` methods:
# First, define a custom style that inherits from `CustomPlanStyle`:

struct MyRadonStyle <: CustomPlanStyle end

# This a style provided by AbstractImageReconstruction, which has a fallback to the usual RecoPlanStyle.

# A `ParallelBeam` stores the directions of the rays and the detector vectors of every view. For a geometry made by
# `parallel_beam`, the angles, the number and size of the detector cells suffice to create it again. We serialize these
# values as a dictionary. For that we override the default `lower` method for the geometry:
using LinearAlgebra
function StructUtils.lower(::MyRadonStyle, value::ParallelBeam)
  return Dict{String, Any}(
    "angles" => [atan(-value.direction[1, k], value.direction[2, k]) for k in 1:size(value.direction, 2)],
    "nu" => value.nu,
    "nv" => value.nv,
    "du" => norm(value.u[:, 1]),
    "dv" => norm(value.v[:, 1]),
  )
end

# This method is called when the fields for the `CustomGeomBackprojectionParameters` are serialized.
# It only holds for geometries without detector offsets, which is enough for our example.
# Now we can serialize using our custom style:
io = IOBuffer()
savePlan(io, reco, field_style=MyRadonStyle())
seekstart(io)
println(String(take!(io)))

# ## Customizing deserialization

# We also need to define how to deserialize our custom representation.
# This is done by overriding the `StructUtils.lift` method:

function StructUtils.lift(::MyRadonStyle, ::Type{<:ParallelBeam}, source::AbstractDict)
  angles = Float64.(source["angles"])
  return parallel_beam(; angles, nu = source["nu"], nv = source["nv"], du = source["du"], dv = source["dv"]), source
end

# Two things of note with this method. According to the StructUtils interface, the lift method returns a tuple with the return value and any side-effects.
# In usual serialization settings for AbstractImageReconstruction, this can be ignored/set to the provided source.
# Secondly our parameter is actually more generic than just the parallel beam. This means we need to record more metadata to support lifting of the correct type:
function StructUtils.lower(::MyRadonStyle, value::ParallelBeam)
  return Dict{String, Any}(
    "angles" => [atan(-value.direction[1, k], value.direction[2, k]) for k in 1:size(value.direction, 2)],
    "nu" => value.nu,
    "nv" => value.nv,
    "du" => norm(value.u[:, 1]),
    "dv" => norm(value.v[:, 1]),
    "_type" => "ParallelBeam",
    "_module" => string(parentmodule(typeof(value)))
  )
end
# Here we followed the convention from AbstractImageReconstruction, which stores `_module` and `_type` for the `RecoPlans`.
# Using that information, we can now define a lift method for the generic `AbstractProjectionGeometry`:
function StructUtils.lift(::MyRadonStyle, ::Type{AbstractProjectionGeometry}, dict::AbstractDict)
  if haskey(dict, "_type") && dict["_type"] == "ParallelBeam"
    return StructUtils.lift(MyRadonStyle(), ParallelBeam, dict)
  end
  return first(StructUtils.lift(RecoPlanStyle(), AbstractProjectionGeometry, dict)), dict
end
# In the above variant, we hardcoded the string to type conversion. AbstractImageReconstruction can also be supplied with modules which can be used
# during deserialization to go from strings to types. For that we can access the scoped value MODULE_DICT inside the lift function:
function StructUtils.lift(::MyRadonStyle, ::Type{AbstractProjectionGeometry}, dict::AbstractDict)
  type = MODULE_DICT[dict["_module"], dict["_type"]]
  return first(StructUtils.lift(MyRadonStyle(), type, dict)), dict
end
# We need to supply modules during deserialization to populate this dictionary.

# ## Testing a round trip

# Finally, we can test that our custom serialization works correctly:

# First, let's print `reco` again:
reco

# Afterwards, we can save and load a plan from an IO buffer:

io = IOBuffer()
savePlan(io, reco, field_style=MyRadonStyle())
seekstart(io)
recoCopy = loadPlan(io, [@__MODULE__, OurRadonReco, CTOperators], field_style=MyRadonStyle())

# The loaded geometry has the same rays as the original one:
recoCopy.geometry.direction ≈ reco.geometry.direction && recoCopy.geometry.u ≈ reco.geometry.u

# For deserialization, we needed to provide the modules where the types are defined. The module dict used within our lift method is populated from these modules.

# This allows the deserializer to "find" the correct types and dispatch to the appropriate `StructUtils.lift` methods.

# The module list should include:
# - Package modules with reconstruction types (e.g., `OurRadonReco`, `CTOperators`)
# - Any custom package modules you've used which contain types using as parameter inputs

# For a more user-friendly system that automatically tracks and discovers modules, see the Plan Storage and Usability How-To.
