# Key entry of an array that a cache computed: the key of the result that contains it, the cache that computed it, the
# generation of its store and the position of the array in the result
struct OriginEntry
  name::Symbol
  generation::Int
  key::Tuple
  path::Tuple
end
Base.isequal(a::OriginEntry, b::OriginEntry) =
  a.name === b.name && a.generation == b.generation && isequal(a.path, b.path) && isequal(a.key, b.key)
Base.hash(a::OriginEntry, h::UInt) = hash(a.key, hash(a.path, hash(a.generation, hash(a.name, hash(OriginEntry, h)))))

struct Cache
  # Scope of the declaration that created the cache
  scope::Symbol
  entries::LRU{Any, Any}
  # Keys whose results are being computed, with the computing task
  pending::Dict{Any, Task}
end

export CacheStore
"""
    CacheStore()

Caches of results of [`@cached`](@ref), one per cache name. Safe to use from several tasks.

Every algorithm holds a store for its `:algorithm` caches and one for its `:shared` caches. The `:shared` store is the
one given to [`withcaches`](@ref) around the construction of the algorithm; without one, the algorithm uses its
`:algorithm` store for both. [`cachesize!`](@ref), [`cacheinfo`](@ref), [`emptycaches!`](@ref) and
[`empty!`](@ref Base.empty!(::Union{CacheStore, AbstractImageReconstructionAlgorithm}, ::Symbol)) work on a store.
"""
mutable struct CacheStore
  const lock::ReentrantLock
  # Notified when a computation ends
  const changed::Threads.Condition
  const caches::Dict{Symbol, Cache}
  # Sizes set with `cachesize!`, they override the declared sizes
  const sizes::Dict{Symbol, Int}
  # Arrays in computed results by `objectid`, without keeping them alive
  const origins::Dict{UInt, Tuple{WeakRef, OriginEntry}}
  # Number of origins after which collected arrays are removed
  originlimit::Int
  # Increased by emptying, so that results computed afterwards have other origins
  generation::Int
  function CacheStore()
    lock = ReentrantLock()
    return new(lock, Threads.Condition(lock), Dict{Symbol, Cache}(), Dict{Symbol, Int}(),
               Dict{UInt, Tuple{WeakRef, OriginEntry}}(), 64, 0)
  end
end
Base.show(io::IO, store::CacheStore) = print(io, "CacheStore(", length(store.caches), " caches)")

"""
    CacheSite

Declaration of one `@cached` method or call: scope, cache name, declared size, names of the key entries for error
messages and, for methods, a version that changes when the method is redefined.
"""
struct CacheSite
  scope::Symbol
  name::Symbol
  maxsize::Int
  argnames::Tuple{Vararg{String}}
  version::Union{Nothing, String}
end

# Stores and modality of the current run
struct CacheContext
  algorithm::CacheStore
  shared::CacheStore
  modality::Any
end

const CACHES = ScopedValue{Union{Nothing, CacheContext}}(nothing)

# Store for the `:shared` caches of algorithms constructed in the current task, set by `withcaches`
const SHAREDSTORE = ScopedValue{Union{Nothing, CacheStore}}(nothing)

export withcaches
"""
    withcaches(f, store::CacheStore)

Call `f()` and return its result. Algorithms constructed in `f`, also nested ones, use `store` for their `:shared`
caches (see [`@cached`](@ref)), so they share these results with each other and with all other algorithms constructed
with `store`. An algorithm constructed outside of `withcaches` uses its own store for its `:shared` caches.

```julia
store = CacheStore()
algo = withcaches(() -> MyAlgorithm(params), store)
cacheinfo(store)
```
"""
withcaches(f, store::CacheStore) = with(f, SHAREDSTORE => store)

# The declaration that creates a cache sets its size
getcache!(store::CacheStore, site::CacheSite) = get!(store.caches, site.name) do
  Cache(site.scope, LRU{Any, Any}(maxsize = get(store.sizes, site.name, site.maxsize)), Dict{Any, Task}())
end

struct NotCached end

# Return the cached result of `key` or compute it with `compute()`
# `inputs()` returns the arguments of the computation; arrays among them get no origins when a result returns them
function getorcompute!(compute, store::CacheStore, site::CacheSite, key::Tuple, inputs)
  status, cache, value = lock(store.lock) do
    cache = getcache!(store, site)
    while (owner = get(cache.pending, key, nothing)) !== nothing
      if owner === current_task()
        throw(ArgumentError("cache `$(site.name)`: the computation of a result needs the same result " *
                            "(a recursive call with the same key)"))
      end
      wait(store.changed)
    end
    value = get(cache.entries, key, NotCached())
    value isa NotCached || return :hit, cache, value
    maxsize = cache_info(cache.entries).maxsize
    maxsize == 0 && return :off, cache, nothing
    # Make room before computing, so that the cache never holds more than `maxsize` results
    resize!(cache.entries; maxsize = max(maxsize - 1 - length(cache.pending), 0))
    resize!(cache.entries; maxsize)
    cache.pending[key] = current_task()
    return :compute, cache, nothing
  end
  status === :hit && return value
  if status === :off
    value = compute()
    lock(() -> recordorigins!(store, site.name, key, value, (), 0, inputarrays(inputs())), store.lock)
    return value
  end

  value = try
    compute()
  catch
    lock(store.lock) do
      delete!(cache.pending, key)
      notify(store.changed)
    end
    rethrow()
  end
  @debug "Computed result of cache `$(site.name)` with scope $(repr(site.scope))" cache = site.name scope = site.scope
  lock(store.lock) do
    delete!(cache.pending, key)
    cache.entries[key] = value
    recordorigins!(store, site.name, key, value, (), 0, inputarrays(inputs()))
    notify(store.changed)
  end
  return value
end

# Depth up to which arrays in results get origins: the result itself is at depth 0
const ORIGIN_DEPTH = 3

skiporigins(x) = isbits(x) || x isa Union{AbstractString, Symbol, Type, Module, Function, Number}

# Arrays in a result get origins, except the inputs that a result passes on: their key entries stay as they are
function recordorigins!(store::CacheStore, name::Symbol, key::Tuple, value, path::Tuple, depth::Int, inputs)
  # Immutable arrays, such as `SparseMatrixCSC`, `Transpose` or views, hold their data in fields, which get origins
  if value isa AbstractArray && ismutable(value)
    any(x -> x === value, inputs) || recordorigin!(store, value, OriginEntry(name, store.generation, key, path))
    return nothing
  end
  (depth >= ORIGIN_DEPTH || skiporigins(value)) && return nothing
  for i in 1:nfields(value)
    isdefined(value, i) || continue
    recordorigins!(store, name, key, getfield(value, i), (path..., i), depth + 1, inputs)
  end
  return nothing
end

# Mutable arrays in the values of a key, at the depths at which results get origins
function inputarrays(values::Tuple)
  arrays = Any[]
  foreach(v -> collectarrays!(arrays, v, 0), values)
  return arrays
end

function collectarrays!(arrays::Vector{Any}, value, depth::Int)
  if value isa AbstractArray && ismutable(value)
    push!(arrays, value)
    return arrays
  end
  value isa Union{ByIdentity, ByContents} && return collectarrays!(arrays, value.value, depth)
  (depth >= ORIGIN_DEPTH || skiporigins(value)) && return arrays
  for i in 1:nfields(value)
    isdefined(value, i) && collectarrays!(arrays, getfield(value, i), depth + 1)
  end
  return arrays
end

function recordorigin!(store::CacheStore, array, origin::OriginEntry)
  id = objectid(array)
  existing = get(store.origins, id, nothing)
  # An array that already has an origin keeps it, for example an input returned as part of a result
  !isnothing(existing) && existing[1].value === array && return nothing
  store.origins[id] = (WeakRef(array), origin)
  if length(store.origins) > store.originlimit
    filter!(p -> !isnothing(last(p)[1].value), store.origins)
    store.originlimit = max(64, 2 * length(store.origins))
  end
  return nothing
end

function lookuporigin(store::CacheStore, array)
  id = objectid(array)
  found = lock(() -> get(store.origins, id, nothing), store.lock)
  isnothing(found) && return nothing
  ref, origin = found
  return ref.value === array ? origin : nothing
end

# Compute a result with caching, if called in a run or a construction; `keyvalues()` returns the values of the key
# entries, `inputs()` the arguments of the computation
function cached(compute, site::CacheSite, keyvalues, inputs)
  context = CACHES[]
  isnothing(context) && return compute()
  store = site.scope === :shared ? context.shared : context.algorithm
  # Caches of an algorithm also use the origins of its shared store
  originshared = store === context.algorithm && context.shared !== store ? context.shared : nothing
  values = keyvalues()
  key = makekey(store, originshared, context.modality, site, values)
  return getorcompute!(compute, store, site, key, inputs)
end
