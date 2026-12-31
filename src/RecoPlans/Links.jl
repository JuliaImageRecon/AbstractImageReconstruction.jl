export link!, unlink!

"""
    link!(fn, target::RecoPlan, name::Symbol, source::RecoPlan, src::Symbol)
    link!(fn, target::RecoPlan, name::Symbol, (source1, :a), (source2, :b), ...)

Link the property `name` of `target` to source properties: while `name` is not set, its value is derived as
`fn(source.src)`, or `fn(source1.a, source2.b, ...)` for several sources. Return `target`.

- The link belongs to the property and is not its value. A set value wins; setting the property to `missing` makes it
  derived again. See [`isderived`](@ref) and [`unlink!`](@ref).
- The sources are stored as paths relative to `target`: up through its parents, then down. So the link stays valid in
  a `copy`, in the plans of sweeps, and when the plan becomes part of another tree. Sources must be in the tree of
  `target`.
- When a source changes, also when a subtree holding a source is replaced, the derived value is computed again and
  written to the `Observable` of the property. If the target is not set, its value is computed at once.
- Derived values are checked and converted like set ones. A source that is missing or does not exist makes the derived
  value `missing`.
- If `fn` throws or returns a value of a wrong type, the change that caused it is undone and a [`PlanError`](@ref)
  names the target and the sources. A link that would make a property depend on itself, directly or through other
  links, is a `PlanError` too.
"""
link!(fn, target::RecoPlan, name::Symbol, source::RecoPlan, src::Symbol) = link!(fn, target, name, (source, src))
function link!(fn, target::RecoPlan, name::Symbol, sources::Tuple{RecoPlan, Symbol}...)
  prop = planproperty(target, name)
  isempty(sources) && throw(PlanError(pathto(target, name), "a link needs at least one source"))
  foreach(s -> planproperty(s...), sources)
  link = PlanLink(fn, SourcePath[sourcepath(target, name, s...) for s in sources])
  for (source, src) in sources
    if dependson(source, src, target, name, Tuple{RecoPlan, Symbol}[])
      throw(PlanError(pathto(target, name), "the link would make `$(pathto(target, name))` depend on itself",
                      sourcenames(target, link)))
    end
  end
  update!(target) do changes
    remember!(changes, prop)
    prop.link = link
    ismissing(prop.set) && push!(changes.recompute, (target, name))
  end
  return target
end

"""
    unlink!(plan::RecoPlan, name::Symbol)

Remove the link of the property `name` of `plan`. A set value stays; a derived value is removed, so the property is
missing. Return `plan`.
"""
function unlink!(plan::RecoPlan, name::Symbol)
  prop = planproperty(plan, name)
  update!(plan) do changes
    remember!(changes, prop)
    prop.link = nothing
    if ismissing(prop.set) && !ismissing(prop.value)
      prop.value = missing
      markwritten!(changes, plan, name)
    end
  end
  return plan
end

# Path of `source.src` relative to `target`
function sourcepath(target::RecoPlan, name::Symbol, source::RecoPlan, src::Symbol)
  ancestors = RecoPlan[]
  p = target
  while !isnothing(p)
    push!(ancestors, p)
    p = parent(p)
  end
  down = PathStep[src]
  p = source
  while true
    i = findfirst(a -> a === p, ancestors)
    isnothing(i) || return SourcePath(i - 1, down)
    q = parent(p)
    if isnothing(q)
      throw(PlanError(pathto(target, name), "the source `$(pathto(source, src))` is not part of the tree of the target",
                      [pathto(source, src)]))
    end
    prepend!(down, parentstep(p))
    p = q
  end
end

# Resolve a source path from `plan`: the plan and name of the source property, or `nothing` if it does not exist.
# Properties on the way are pushed to `visited`.
function resolvesource(plan::RecoPlan, source::SourcePath, visited = nothing)
  current = plan
  for _ in 1:source.up
    current = parent(current)
    isnothing(current) && return nothing
  end
  holder = nothing
  for step in source.down
    if step isa Symbol
      current isa RecoPlan || return nothing
      prop = get(properties(current), step, nothing)
      isnothing(prop) && return nothing
      isnothing(visited) || push!(visited, (current, step))
      holder = (current, step)
      current = prop.value
    else
      current isa AbstractVector && checkbounds(Bool, current, step) || return nothing
      current = current[step]
    end
  end
  return holder
end

# Path of a source for messages: from the root if the plan it goes up to exists
function sourcename(plan::RecoPlan, source::SourcePath)
  base = plan
  for _ in 1:source.up
    isnothing(parent(base)) && return repeat("../", source.up) * pathstring(source.down)
    base = parent(base)
  end
  return pathstring(vcat(pathsteps(base), source.down))
end
sourcenames(plan::RecoPlan, link::PlanLink) = String[sourcename(plan, s) for s in link.sources]

# Whether the value of `plan.name` depends on `target.tname` through links
function dependson(plan::RecoPlan, name::Symbol, target::RecoPlan, tname::Symbol, seen::Vector{Tuple{RecoPlan, Symbol}})
  plan === target && name === tname && return true
  any(s -> s[1] === plan && s[2] === name, seen) && return false
  push!(seen, (plan, name))
  link = properties(plan)[name].link
  isnothing(link) && return false
  for source in link.sources
    found = resolvesource(plan, source)
    !isnothing(found) && dependson(found..., target, tname, seen) && return true
  end
  return false
end

# Linked properties of the tree below `plan`
function linkedproperties(plan::RecoPlan)
  result = Tuple{RecoPlan, Symbol}[]
  foreachplan(plan) do p
    for name in propertynames(p)
      isnothing(properties(p)[name].link) || push!(result, (p, name))
    end
  end
  return result
end

# Value derived by the link of `plan.name` and an error or `nothing`
function derive(plan::RecoPlan, name::Symbol, link::PlanLink)
  values = Any[]
  for source in link.sources
    found = resolvesource(plan, source)
    isnothing(found) && return missing, nothing
    value = properties(found[1])[found[2]].value
    ismissing(value) && return missing, nothing
    push!(values, value)
  end
  names = sourcenames(plan, link)
  sources = join(map(n -> "`$n`", names), ", ")
  result = try
    link.fn(values...)
  catch err
    return missing, PlanError(pathto(plan, name), "the link from $sources failed: $(sprint(showerror, err))", names)
  end
  ismissing(result) && return missing, nothing
  if result isa RecoPlan || containsplans(result) || result isa PlanTarget
    return missing, PlanError(pathto(plan, name), "the link from $sources returned a plan or parameters", names)
  end
  try
    return checkvalue(plan, name, result), nothing
  catch err
    err isa PlanError || rethrow()
    cause = err.cause isa Exception ? sprint(showerror, err.cause) : err.cause
    return missing, PlanError(pathto(plan, name), "the link from $sources gave a wrong value: $cause", names)
  end
end

# Derive the linked properties of the tree of `root` that the changes affect, until no derived value changes
function propagate!(root::RecoPlan, changes::Changes, errors::Vector{PlanError})
  linked = Tuple{RecoPlan, Symbol, Vector{Tuple{RecoPlan, Symbol}}}[]
  for (p, name) in linkedproperties(root)
    visited = Tuple{RecoPlan, Symbol}[]
    foreach(source -> resolvesource(p, source, visited), properties(p)[name].link.sources)
    push!(linked, (p, name, visited))
  end
  isempty(linked) && return nothing
  queue = Tuple{RecoPlan, Symbol}[]
  enqueue!(p, name) = any(q -> q[1] === p && q[2] === name, queue) || push!(queue, (p, name))
  affected!(p, name) = for (q, qname, visited) in linked
    any(v -> v[1] === p && v[2] === name, visited) && enqueue!(q, qname)
  end
  for (p, name) in changes.recompute
    any(l -> l[1] === p && l[2] === name, linked) && enqueue!(p, name)
  end
  foreach(w -> affected!(w...), copy(changes.written))
  counts = IdDict{PlanProperty, Int}()
  while !isempty(queue)
    p, name = popfirst!(queue)
    prop = properties(p)[name]
    (isnothing(prop.link) || !ismissing(prop.set)) && continue
    counts[prop] = get(counts, prop, 0) + 1
    if counts[prop] > length(linked) + 1
      push!(errors, PlanError(pathto(p, name), "the links of the plan depend on each other in a cycle",
                              sourcenames(p, prop.link)))
      return nothing
    end
    value, err = derive(p, name, prop.link)
    if !isnothing(err)
      push!(errors, err)
      return nothing
    end
    remember!(changes, prop)
    prop.value = value
    markwritten!(changes, p, name)
    affected!(p, name)
  end
  return nothing
end
