"""
    AbstractModality

Abstract type of imaging modalities. A package defines a subtype and returns an instance of it from
[`modality`](@ref AbstractImageReconstruction.modality) for its algorithms. The modality selects the methods of
[`cachekey`](@ref AbstractImageReconstruction.cachekey) that apply in a run.
"""
abstract type AbstractModality end

"""
    modality(::Type{<:AbstractImageReconstructionAlgorithm})

Return the modality of an algorithm type, an [`AbstractModality`](@ref) or `nothing` (the default). Packages define it
on their abstract algorithm type:

```julia
struct MyModality <: AbstractModality end
AbstractImageReconstruction.modality(::Type{<:AbstractMyAlgorithm}) = MyModality()
```
"""
modality(::Type{<:AbstractImageReconstructionAlgorithm}) = nothing

struct NoCacheKey end

"""
    cachekey(modality, x)
    cachekey(x)

Return a value that identifies the contents of `x` in the key of a cached result, see [`@cached`](@ref). Packages
define methods for their types, for example for a file by its path and modification time:

```julia
AbstractImageReconstruction.cachekey(file::MyFile) = (file.path, mtime(file.path))
```

The returned value is turned into a key entry by the same rules as an argument, together with the type of `x`. It may
use [`byidentity`](@ref) and [`bycontents`](@ref). Returning `x` itself is an error.

In a run of an algorithm whose [`modality`](@ref AbstractImageReconstruction.modality) is not `nothing`,
`cachekey(modality, x)` is called, which falls back to `cachekey(x)`. Methods for a modality apply only to its
algorithms. The default of `cachekey(x)` returns an internal marker, after which the default rules of `@cached` apply.
"""
cachekey(modality, x) = cachekey(x)
cachekey(x) = NoCacheKey()

struct ByIdentity{T}
  value::T
end
struct ByContents{T <: AbstractArray}
  value::T
end

"""
    byidentity(x)

Mark `x` to enter the key of a cached result by its identity (`===`): the cached result is used again for the same
object. This promises that `x` is not changed in place. The key does not keep `x` alive.

In the call form of [`@cached`](@ref), an argument may be wrapped directly; the function receives `x`:

```julia
op = @cached :algorithm prepareoperator(byidentity(S))
```
"""
byidentity(x) = ByIdentity(x)

"""
    bycontents(x::AbstractArray)

Mark the array `x` to enter the key of a cached result by a SHA-256 digest of its elements, whatever its size. Arrays
that are not `Array`, for example GPU arrays, are copied to the host for the digest. Arrays of elements that are not
bits types enter with the key entries of their elements.

In the call form of [`@cached`](@ref), an argument may be wrapped directly; the function receives `x`.
"""
bycontents(x::AbstractArray) = ByContents(x)

unwrapkey(x) = x
unwrapkey(x::ByIdentity) = x.value
unwrapkey(x::ByContents) = x.value

# Markers that start key entries of different kinds
struct CacheKeyTag end
struct DigestTag end
struct ElementsTag end
struct UndefTag end

# Key entry of a mutable object by its identity, without keeping it alive
struct IdentityEntry
  ref::WeakRef
  id::UInt
end
function Base.isequal(a::IdentityEntry, b::IdentityEntry)
  a.id == b.id || return false
  value = a.ref.value
  return !isnothing(value) && value === b.ref.value
end
Base.hash(a::IdentityEntry, h::UInt) = hash(a.id, hash(IdentityEntry, h))

# Key entry of a value compared with `===`
struct EgalEntry
  value::Any
end
Base.isequal(a::EgalEntry, b::EgalEntry) = a.value === b.value
Base.hash(a::EgalEntry, h::UInt) = hash(objectid(a.value), hash(EgalEntry, h))

# Arrays up to this number of bytes enter keys with their contents
const SMALL_ARRAY_BYTES = 1 << 20
# Nesting depth of key entries after which a value is considered cyclic
const MAX_KEY_DEPTH = 64

# Where a key is computed: the store of the cache, the plan store whose origins an algorithm cache also uses, the
# modality of the run, and the cache and argument for error messages
struct KeyContext
  store::CacheStore
  originplan::Union{Nothing, CacheStore}
  modality::Any
  cachename::Symbol
  argname::String
end

function makekey(store::CacheStore, originplan, modality, site::CacheSite, values::Tuple)
  if length(values) != length(site.argnames)
    throw(ArgumentError("cache `$(site.name)`: $(length(values)) key values for $(length(site.argnames)) names"))
  end
  entries = map(values, site.argnames) do value, argname
    keyentry(KeyContext(store, originplan, modality, site.name, argname), value, 0)
  end
  return isnothing(site.version) ? entries : (site.version, site.name, entries...)
end

function keyentry(kc::KeyContext, x, depth::Int)
  if depth > MAX_KEY_DEPTH
    throw(ArgumentError("cache `$(kc.cachename)`: argument `$(kc.argname)` is nested deeper than $MAX_KEY_DEPTH " *
                        "levels (cyclic?) at a value of type $(typeof(x)); pass `key` or define `cachekey`"))
  end
  if x isa AbstractArray && ismutable(x)
    origin = findorigin(kc, x)
    isnothing(origin) || return origin
  end
  k = isnothing(kc.modality) ? cachekey(x) : cachekey(kc.modality, x)
  if !(k isa NoCacheKey)
    if k === x
      throw(ArgumentError("cache `$(kc.cachename)`: `cachekey` of argument `$(kc.argname)` of type $(typeof(x)) " *
                          "returns the value itself"))
    end
    return (CacheKeyTag(), typeof(x), keyentry(kc, k, depth + 1))
  end
  return defaultentry(kc, x, depth)
end

function findorigin(kc::KeyContext, x)
  origin = lookuporigin(kc.store, x)
  if isnothing(origin) && !isnothing(kc.originplan)
    origin = lookuporigin(kc.originplan, x)
  end
  return origin
end

const ValueLike = Union{Number, AbstractString, Symbol, AbstractChar, Nothing, Missing, Type, Module}

defaultentry(kc::KeyContext, x::ValueLike, depth) = (typeof(x), x)
defaultentry(kc::KeyContext, x::ByIdentity, depth) = identityentry(x.value)
defaultentry(kc::KeyContext, x::ByContents, depth) = contentsentry(kc, x.value, depth)
defaultentry(kc::KeyContext, x::Union{Tuple, NamedTuple}, depth) =
  (typeof(x), map(v -> keyentry(kc, v, depth + 1), Tuple(x))...)
defaultentry(kc::KeyContext, x::AbstractImageReconstructionParameters, depth) = fieldsentry(kc, x, depth)
function defaultentry(kc::KeyContext, x::AbstractImageReconstructionAlgorithm, depth)
  fields = visiblefields(typeof(x))
  return (typeof(x), map(f -> keyentry(kc, getfield(x, f), depth + 1), fields)...)
end
# Ranges are values, not data
defaultentry(kc::KeyContext, x::AbstractRange, depth) = fieldsentry(kc, x, depth)

function defaultentry(kc::KeyContext, x::AbstractArray, depth)
  T = eltype(x)
  if isbitstype(T)
    nbytes = length(x) * sizeof(T)
    nbytes <= SMALL_ARRAY_BYTES || throw(largearrayerror(kc, x, nbytes))
    haspadding(T) || return digestentry(x)
  elseif length(x) * sizeof(Ptr{Cvoid}) > SMALL_ARRAY_BYTES
    throw(largearrayerror(kc, x, length(x) * sizeof(Ptr{Cvoid})))
  end
  return elemententry(kc, x, depth)
end

function defaultentry(kc::KeyContext, x, depth)
  # Functions with a name and other singletons
  isdefined(typeof(x), :instance) && return (typeof(x), x)
  if ismutable(x)
    throw(ArgumentError("cache `$(kc.cachename)`: argument `$(kc.argname)` holds a value of the mutable type " *
                        "$(typeof(x)), which has no cache key; define `AbstractImageReconstruction.cachekey` " *
                        "for $(typeof(x)) or pass `key` to `@cached`"))
  end
  isbits(x) && return (typeof(x), EgalEntry(x))
  # Immutable structs and closures
  return fieldsentry(kc, x, depth)
end

function fieldsentry(kc::KeyContext, x, depth)
  entries = ntuple(nfields(x)) do i
    isdefined(x, i) ? keyentry(kc, getfield(x, i), depth + 1) : UndefTag()
  end
  return (typeof(x), entries...)
end

function largearrayerror(kc::KeyContext, x, nbytes)
  return ArgumentError("cache `$(kc.cachename)`: argument `$(kc.argname)` holds an array of type $(typeof(x)) " *
                       "with $(Base.format_bytes(nbytes)), more than 1 MiB, and " *
                       "no origin in the cache; pass `key` to `@cached`, define `AbstractImageReconstruction." *
                       "cachekey` or wrap it with `byidentity` or `bycontents`")
end

function identityentry(x)
  ismutable(x) && return IdentityEntry(WeakRef(x), objectid(x))
  return EgalEntry(x)
end

function contentsentry(kc::KeyContext, x::AbstractArray, depth)
  isbitstype(eltype(x)) && return digestentry(x)
  return elemententry(kc, x, depth)
end

function elemententry(kc::KeyContext, x::AbstractArray, depth)
  assigned(i) = !(x isa Array) || isassigned(x, i)
  elements = Any[assigned(i) ? keyentry(kc, x[i], depth + 1) : UndefTag() for i in eachindex(x)]
  return (ElementsTag(), eltype(x), size(x), elements)
end

function digestentry(x::AbstractArray)
  host = x isa Array ? x : Array(x)
  T = eltype(host)
  digest = GC.@preserve host begin
    bytes = unsafe_wrap(Array, Ptr{UInt8}(pointer(host)), length(host) * sizeof(T))
    sha256(bytes)
  end
  return (DigestTag(), T, size(x), digest)
end

# Bits types with padding have bytes of undefined value, they do not enter digests
function haspadding(T::DataType)
  (isprimitivetype(T) || fieldcount(T) == 0) && return false
  total = 0
  for i in 1:fieldcount(T)
    FT = fieldtype(T, i)
    haspadding(FT) && return true
    total += sizeof(FT)
  end
  return total != sizeof(T)
end
haspadding(T) = true
