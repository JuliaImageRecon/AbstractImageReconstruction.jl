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
struct CacheStore
  lock::ReentrantLock
  # Notified when a computation ends
  changed::Threads.Condition
  caches::Dict{Symbol, Cache}
  # Sizes set with `cachesize!`, they override the declared sizes
  sizes::Dict{Symbol, Int}
  function CacheStore()
    lock = ReentrantLock()
    return new(lock, Threads.Condition(lock), Dict{Symbol, Cache}(), Dict{Symbol, Int}())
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
function getorcompute!(compute, store::CacheStore, site::CacheSite, key::Tuple)
  status, cache, found = lock(store.lock) do
    results = getcache!(store, site)
    while (owner = get(results.pending, key, nothing)) !== nothing
      if owner === current_task()
        throw(ArgumentError("cache `$(site.name)`: the computation of a result needs the same result " *
                            "(a recursive call with the same key)"))
      end
      wait(store.changed)
    end
    hit = get(results.entries, key, NotCached())
    hit isa NotCached || return :hit, results, hit
    maxsize = cache_info(results.entries).maxsize
    maxsize == 0 && return :off, results, nothing
    # Make room before computing, so that the cache never holds more than `maxsize` results
    resize!(results.entries; maxsize = max(maxsize - 1 - length(results.pending), 0))
    resize!(results.entries; maxsize)
    results.pending[key] = current_task()
    return :compute, results, nothing
  end
  status === :hit && return found
  status === :off && return compute()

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
    notify(store.changed)
  end
  return value
end

# Compute a result with caching, if called in a run or a construction; `keyvalues()` returns the values of the key
# entries
function cached(compute, site::CacheSite, keyvalues)
  context = CACHES[]
  isnothing(context) && return compute()
  store = site.scope === :shared ? context.shared : context.algorithm
  return getorcompute!(compute, store, site, makekey(context.modality, site, keyvalues()))
end
