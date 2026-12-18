# Key entry of an array that a cache computed: the key of the result that contains it, the cache that computed it and
# the position of the array in the result
struct OriginEntry
  name::Symbol
  # Emptying a cache increments its epoch, so that results computed afterwards have other origins
  epoch::Int
  key::Tuple
  path::Tuple
end
Base.isequal(a::OriginEntry, b::OriginEntry) =
  a.name === b.name && a.epoch == b.epoch && isequal(a.path, b.path) && isequal(a.key, b.key)
Base.hash(a::OriginEntry, h::UInt) = hash(a.key, hash(a.path, hash(a.epoch, hash(a.name, hash(OriginEntry, h)))))

mutable struct CacheEntry
  const value::Any
  lastused::Int
end

mutable struct Cache
  const name::Symbol
  # Scope of the declaration that created the cache
  const scope::Symbol
  # Number of results kept as declared by the declaration that created the cache
  const maxsize::Int
  const entries::Dict{Any, CacheEntry}
  # Keys whose results are being computed, with the computing task
  const pending::Dict{Any, Task}
  hits::Int
  misses::Int
  epoch::Int
  Cache(name, scope, maxsize) = new(name, scope, maxsize, Dict{Any, CacheEntry}(), Dict{Any, Task}(), 0, 0, 0)
end

"""
    CacheStore(scope::Symbol)

Caches of a plan (`scope = :plan`) or of an algorithm (`scope = :algorithm`), one per cache name. Safe to use from
several tasks.
"""
mutable struct CacheStore
  const scope::Symbol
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
  # Clock of the least recently used order
  tick::Int
  function CacheStore(scope::Symbol)
    lock = ReentrantLock()
    return new(scope, lock, Threads.Condition(lock), Dict{Symbol, Cache}(), Dict{Symbol, Int}(),
               Dict{UInt, Tuple{WeakRef, OriginEntry}}(), 64, 0)
  end
end
Base.show(io::IO, store::CacheStore) = print(io, "CacheStore(", repr(store.scope), ", ", length(store.caches),
                                            " caches)")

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
  plan::CacheStore
  modality::Any
end

const CACHES = ScopedValue{Union{Nothing, CacheContext}}(nothing)

algorithmstore(algo::AbstractImageReconstructionAlgorithm) = internals(algo).caches::CacheStore

function planstore(algo::AbstractImageReconstructionAlgorithm)
  store = internals(algo).plancaches
  return isnothing(store) ? algorithmstore(algo) : store::CacheStore
end

# The pair for `with` that sets the stores of a run of `algo`. A run within a run keeps the stores of the outer run.
function cachescope(algo::AbstractImageReconstructionAlgorithm)
  outer = CACHES[]
  m = modality(typeof(algo))
  context = if isnothing(outer)
    CacheContext(algorithmstore(algo), planstore(algo), m)
  else
    CacheContext(outer.algorithm, outer.plan, m)
  end
  return CACHES => context
end

effectivesize(store::CacheStore, cache::Cache) = get(store.sizes, cache.name, cache.maxsize)

function getcache!(store::CacheStore, site::CacheSite)
  cache = get(store.caches, site.name, nothing)
  if isnothing(cache)
    # The declaration that creates a cache sets its size
    cache = Cache(site.name, site.scope, site.maxsize)
    store.caches[site.name] = cache
  end
  return cache
end

# Drop least recently used results until at most `limit` are left
function evict!(cache::Cache, limit::Int)
  while length(cache.entries) > max(limit, 0)
    oldest = nothing
    oldesttick = typemax(Int)
    for (key, entry) in cache.entries
      if entry.lastused < oldesttick
        oldest = key
        oldesttick = entry.lastused
      end
    end
    delete!(cache.entries, oldest)
  end
  return cache
end

tick!(store::CacheStore) = (store.tick += 1)

# Return the cached result of `key` or compute it with `compute()`
# `inputs()` returns the arguments of the computation; arrays among them get no origins when a result returns them
function getorcompute!(compute, store::CacheStore, site::CacheSite, key::Tuple, inputs)
  # One of (:hit, value), (:off, nothing) or (:compute, epoch)
  status, cache, payload = lock(store.lock) do
    cache = getcache!(store, site)
    while true
      if effectivesize(store, cache) == 0
        cache.misses += 1
        return :off, cache, nothing
      end
      entry = get(cache.entries, key, nothing)
      if !isnothing(entry)
        cache.hits += 1
        entry.lastused = tick!(store)
        return :hit, cache, entry.value
      end
      owner = get(cache.pending, key, nothing)
      isnothing(owner) && break
      if owner === current_task()
        throw(ArgumentError("cache `$(site.name)`: the computation of a result needs the same result " *
                            "(a recursive call with the same key)"))
      end
      wait(store.changed)
    end
    cache.misses += 1
    # Make room before computing, so that the cache never holds more than `maxsize` results
    evict!(cache, effectivesize(store, cache) - 1 - length(cache.pending))
    cache.pending[key] = current_task()
    return :compute, cache, cache.epoch
  end
  status === :hit && return payload
  if status === :off
    value = compute()
    lock(() -> recordorigins!(store, cache, key, value, (), 0, inputarrays(inputs())), store.lock)
    return value
  end
  epoch = payload::Int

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
    maxsize = effectivesize(store, cache)
    # A result computed before the cache was emptied is not stored, but its arrays get origins of the old epoch
    if cache.epoch == epoch && maxsize > 0
      evict!(cache, maxsize - 1)
      cache.entries[key] = CacheEntry(value, tick!(store))
    end
    recordorigins!(store, cache, key, value, (), 0, inputarrays(inputs()), epoch)
    notify(store.changed)
  end
  return value
end

# Depth up to which arrays in results get origins: the result itself is at depth 0
const ORIGIN_DEPTH = 3

skiporigins(x) = isbits(x) || x isa Union{AbstractString, Symbol, Type, Module, Function, Number}

# Arrays in a result get origins, except the inputs that a result passes on: their key entries stay as they are
function recordorigins!(store::CacheStore, cache::Cache, key::Tuple, value, path::Tuple, depth::Int, inputs,
                        epoch::Int = cache.epoch)
  if value isa AbstractArray
    if ismutable(value) && !any(x -> x === value, inputs)
      recordorigin!(store, value, OriginEntry(cache.name, epoch, key, path))
    end
    return nothing
  end
  (depth >= ORIGIN_DEPTH || skiporigins(value)) && return nothing
  for i in 1:nfields(value)
    isdefined(value, i) || continue
    recordorigins!(store, cache, key, getfield(value, i), (path..., i), depth + 1, inputs, epoch)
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
  if value isa AbstractArray
    ismutable(value) && push!(arrays, value)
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

# Compute a result with caching, if called in a run; `keyvalues()` returns the values of the key entries, `inputs()`
# the arguments of the computation
function cached(compute, site::CacheSite, keyvalues, inputs)
  context = CACHES[]
  isnothing(context) && return compute()
  store = site.scope === :plan ? context.plan : context.algorithm
  # Caches of an algorithm also use the origins of its plan
  originplan = store === context.algorithm && context.plan !== store ? context.plan : nothing
  values = keyvalues()
  key = makekey(store, originplan, context.modality, site, values)
  return getorcompute!(compute, store, site, key, inputs)
end
