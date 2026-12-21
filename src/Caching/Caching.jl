# Caching of results of steps and calls, declared with `@cached`
#
# Stores.jl (included by AlgorithmInterface.jl): caches, stores, the scoped stores of a run and of a construction,
# lookup and computation
# Keys.jl: key entries of values (origins, `cachekey`, defaults)
# Macro.jl: the `@cached` macro
# Interface.jl: functions on stores and algorithms (`cachesize!`, `cacheinfo`, ...)

include("Keys.jl")
include("Macro.jl")
include("Interface.jl")

export @cached, byidentity, bycontents, cachesize!, emptycaches!, cacheinfo
@compat public cachekey
