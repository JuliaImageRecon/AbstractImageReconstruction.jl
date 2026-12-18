# Caching of results of steps and calls, declared with `@cached`
#
# Stores.jl: caches, stores, the scoped stores of a run, lookup and computation
# Keys.jl: key entries of values (origins, `cachekey`, defaults)
# Macro.jl: the `@cached` macro
# Interface.jl: functions on plans and algorithms (`cachesize!`, `cacheinfo`, ...)

include("Stores.jl")
include("Keys.jl")
include("Macro.jl")
include("Interface.jl")

export @cached, AbstractModality, byidentity, bycontents, cachesize!, emptycaches!, cacheinfo
@compat public cachekey, modality
