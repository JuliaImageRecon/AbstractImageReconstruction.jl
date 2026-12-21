cachestore(store::CacheStore) = store
cachestore(algo::AbstractImageReconstructionAlgorithm) = internals(algo).caches

const CacheOwner = Union{CacheStore, AbstractImageReconstructionAlgorithm}

"""
    cachesize!(store::CacheStore, name::Symbol, n::Integer)
    cachesize!(algo::AbstractImageReconstructionAlgorithm, name::Symbol, n::Integer)

Keep at most `n` results in the cache `name` of `store` or of the `:algorithm` store of `algo`, instead of the
`maxsize` of [`@cached`](@ref). Least recently used results beyond `n` are dropped right away; `n = 0` empties the
cache and turns it off. Return `n`.
"""
function cachesize!(owner::CacheOwner, name::Symbol, n::Integer)
  n >= 0 || throw(ArgumentError("size of cache `$name` must be nonnegative, got $n"))
  store = cachestore(owner)
  lock(store.lock) do
    store.sizes[name] = n
    haskey(store.caches, name) && resize!(store.caches[name].entries; maxsize = n)
  end
  return n
end

"""
    empty!(store::CacheStore, name::Symbol)
    empty!(algo::AbstractImageReconstructionAlgorithm, name::Symbol)

Drop all results of the cache `name` of `store` or of the `:algorithm` store of `algo` and reset its numbers of hits
and misses. Arrays computed afterwards have new origins, so caches that take them as inputs compute again.
"""
function Base.empty!(owner::CacheOwner, name::Symbol)
  store = cachestore(owner)
  lock(store.lock) do
    haskey(store.caches, name) && empty!(store.caches[name].entries)
    store.generation += 1
  end
  return owner
end

"""
    emptycaches!(store::CacheStore)
    emptycaches!(algo::AbstractImageReconstructionAlgorithm)

Drop all results of all caches of `store` or of the `:algorithm` store of `algo`, for example after a function used
in a cached call was redefined or a file read by a cached step was changed.
"""
function emptycaches!(owner::CacheOwner)
  store = cachestore(owner)
  lock(store.lock) do
    foreach(cache -> empty!(cache.entries), values(store.caches))
    store.generation += 1
  end
  return owner
end

"""
    cacheinfo(store::CacheStore)
    cacheinfo(algo::AbstractImageReconstructionAlgorithm)
    cacheinfo(store_or_algo, name::Symbol)

Return a vector with one named tuple per cache of `store` or of the `:algorithm` store of `algo`, sorted by name, with
the properties `name`, `scope` (of the `@cached` declaration), `hits`, `misses`, `entries` (number of results),
`maxsize` and `bytes` (`Base.summarysize` of the results). With `name`, return the named tuple of the cache `name`, or
`nothing` if the store has no such cache.
"""
function cacheinfo(owner::CacheOwner)
  store = cachestore(owner)
  snapshot = lock(store.lock) do
    [(name, cache.scope, cache_info(cache.entries), collect(values(cache.entries))) for (name, cache) in store.caches]
  end
  info = map(snapshot) do (name, scope, c, results)
    (; name, scope, c.hits, c.misses, entries = c.currentsize, c.maxsize, bytes = Base.summarysize(results))
  end
  return sort!(info; by = c -> string(c.name))
end
function cacheinfo(owner::CacheOwner, name::Symbol)
  info = cacheinfo(owner)
  i = findfirst(c -> c.name === name, info)
  return isnothing(i) ? nothing : info[i]
end
