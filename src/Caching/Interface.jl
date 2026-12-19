# The store of a plan is the store of its root plan
cachestore(plan::RecoPlan) = getfield(root(plan), :caches)
cachestore(algo::AbstractImageReconstructionAlgorithm) = algorithmstore(algo)

# Called by `build`: the algorithm uses the store of the plan for `:plan` caches
function setplanstore!(algo::AbstractImageReconstructionAlgorithm, plan::RecoPlan)
  internals(algo).plancaches = cachestore(plan)
  return algo
end

# Called by `build`: an algorithm nested in `outer` uses the stores of `outer`
function sharecaches!(inner::AbstractImageReconstructionAlgorithm, outer::AbstractImageReconstructionAlgorithm)
  internals(inner).caches = internals(outer).caches
  internals(inner).plancaches = internals(outer).plancaches
  return inner
end

const CacheOwner = Union{RecoPlan, AbstractImageReconstructionAlgorithm}

"""
    cachesize!(plan::RecoPlan, name::Symbol, n::Integer)
    cachesize!(algo::AbstractImageReconstructionAlgorithm, name::Symbol, n::Integer)

Keep at most `n` results in the cache `name` of the plan store or of the algorithm store, instead of the `maxsize` of
[`@cached`](@ref). Least recently used results beyond `n` are dropped right away; `n = 0` empties the cache and turns
it off. Return `n`.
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
    empty!(plan::RecoPlan, name::Symbol)
    empty!(algo::AbstractImageReconstructionAlgorithm, name::Symbol)

Drop all results of the cache `name` of the plan store or of the algorithm store and reset its numbers of hits and
misses. Arrays computed afterwards have new origins, so caches that take them as inputs compute again.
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
    emptycaches!(plan::RecoPlan)
    emptycaches!(algo::AbstractImageReconstructionAlgorithm)

Drop all results of all caches of the plan store or of the algorithm store, for example after a function used in a
cached call was redefined or a file read by a cached step was changed.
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
    cacheinfo(plan::RecoPlan)
    cacheinfo(algo::AbstractImageReconstructionAlgorithm)

Return a vector with one named tuple per cache of the plan store or of the algorithm store, sorted by name, with the
properties `name`, `scope` (of the `@cached` declaration), `hits`, `misses`, `entries` (number of results),
`maxsize` and `bytes` (`Base.summarysize` of the results).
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
