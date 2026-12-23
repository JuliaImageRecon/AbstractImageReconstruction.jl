function Base.show(io::IO, plan::RecoPlan{T}) where {T}
  print(io, "RecoPlan{$T}($(join(propertynames(plan), ", ")))")
end

function Base.show(io::IO, ::MIME"text/plain", plan::AbstractRecoPlan{T}) where {T}
  if get(io, :compact, false)
    show(io, plan)
  else
    showtree(io, plan)
  end
end

const INDENT = "   "
const PIPE   = "\u2502  "
const TEE    = "\u251c\u2500 "
const ELBOW  = "\u2514\u2500 "

muted(io, text) = printstyled(io, text; color = :light_black)

function showtree(io::IO, plan::RecoPlan{T}, indent::String = "", depth::Int = 1) where {T}
  io = IOContext(io, :limit => true, :compact => true)
  if depth == 1
    print(io, indent, "RecoPlan{$T}", "\n")
  end
  props = propertynames(plan)
  defaults = fielddefaults(T)
  for (i, name) in enumerate(props)
    showproperty(io, plan, name, defaults, indent, i == length(props), depth)
  end
end

function showproperty(io::IO, plan::RecoPlan, name::Symbol, defaults, indent, islast, depth)
  prop = properties(plan)[name]
  value = prop.value
  print(io, indent, islast ? ELBOW : TEE)
  if value isa RecoPlan
    print(io, name, "::RecoPlan{", typeof(value).parameters[1], "}\n")
    showtree(io, value, indent * (islast ? INDENT : PIPE), depth + 1)
  elseif containsplans(value)
    print(io, name, "::", nameof(typeof(value)), "\n")
    showentries(io, value, indent * (islast ? INDENT : PIPE), depth)
  elseif !ismissing(value)
    print(io, name, " = ", value)
    isderived(plan, name) && muted(io, " (derived from " * linksources(plan, prop.link) * ")")
    print(io, "\n")
  else
    default = isnothing(defaults) ? nothing : get(defaults, name, nothing)
    if !isnothing(prop.link)
      print(io, name)
      muted(io, " (" * linkstate(plan, prop.link) * ")")
    elseif !isnothing(default)
      muted(io, "$name = $default (default)")
    elseif !isnothing(defaults)
      print(io, name)
      printstyled(io, " (missing, required)"; color = :yellow)
    else
      print(io, name)
    end
    print(io, "\n")
  end
end

function showentries(io::IO, entries::AbstractVector, indent, depth)
  for (i, entry) in enumerate(entries)
    islast = i == length(entries)
    print(io, indent, islast ? ELBOW : TEE, "[", i, "]")
    if entry isa RecoPlan
      print(io, "::RecoPlan{", typeof(entry).parameters[1], "}\n")
      showtree(io, entry, indent * (islast ? INDENT : PIPE), depth + 1)
    else
      print(io, " = ", entry, "\n")
    end
  end
end

linksources(plan::RecoPlan, link::PlanLink) = join(map(n -> "`$n`", sourcenames(plan, link)), ", ")

# Why a linked property has no value: a source is missing or does not exist
function linkstate(plan::RecoPlan, link::PlanLink)
  for source in link.sources
    found = resolvesource(plan, source)
    if isnothing(found)
      return "linked to `$(sourcename(plan, source))`, which does not exist"
    end
  end
  return "derived from " * linksources(plan, link) * ", a source is missing"
end
