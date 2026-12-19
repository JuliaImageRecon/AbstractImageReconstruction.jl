module AbstractImageReconstruction

using TOML
using Observables
using AbstractTrees
using StructUtils
using ScopedValues
using Compat
using SHA
using LRUCache: LRU, cache_info

import AbstractTrees: parent, children
import Base: fieldtypes, fieldtype, ismissing, propertynames
import Base: getindex, setindex!

include("AlgorithmInterface.jl")
include("StructTransforms.jl")
include("Modalities.jl")
include("RecoPlans/RecoPlans.jl")
include("Caching/Caching.jl")

@compat public perform, prepare, internals, algorithmtype, fielddefaults

end # module
