@compat public help

"""
    help(form::RecoForm)
    help(form::RecoForm, key)
    help(m::AbstractModality, name::AbstractString)
    help(m::AbstractModality, name::AbstractString, key)
    help(m::AbstractModality)

A description of all settings of `form`, or of the setting `key`: the values, limits and help texts, and for a setting
with choices what each choice does and which settings it has. In contrast to a printed form, this includes the choices that
are not chosen. With `m` and `name`, the form of this name in the registry of `m`, and with `m` alone, the list of
[`RecoForms`](@ref).

A setting that several choices have is described once. The values next to the name of a choice are those that the settings
get with it; `(required)` marks settings that need one.
"""
help(form::RecoForm) = FormHelp(form, nothing)
help(form::RecoForm, key) = (findentry(form, key); FormHelp(form, Symbol(key)))
help(style::AbstractPlanStyle, name::AbstractString) = help(RecoForm(style, name))
help(style::AbstractPlanStyle, name::AbstractString, key) = help(RecoForm(style, name), key)
help(style::AbstractPlanStyle) = RecoForms(style)

# The description of a form or of the setting `key`, printed in full by `show` for text
struct FormHelp
  form::RecoForm
  key::Union{Nothing, Symbol}
end
Base.show(io::IO, h::FormHelp) = print(io, "FormHelp(", isnothing(h.key) ? "" : "$(h.key) of ", h.form, ")")

function Base.show(io::IO, ::MIME"text/plain", h::FormHelp)
  if !isnothing(h.key)
    found = holdersof(h.form, h.key)
    for (i, (holder, e)) in enumerate(found)
      i > 1 && print(io, "\n\n")
      showhelp(io, holder, e, 0; value = true)
      choices = [join(choices, " and ") for (other, choices) in entrieswith(h.form, h.key)
                 if description(other) == description(e)]
      all(isempty, choices) || showtext(io, "Exists only with " * join(choices, " or ") * ".", 2)
    end
    return nothing
  end
  printstyled(io, something(label(h.form), "RecoForm"); bold = true)
  isnothing(helptext(h.form)) || showtext(io, helptext(h.form), 0)
  for group in sort!(unique(e.group for e in formentries(h.form)); by = !isnothing)
    print(io, "\n")
    isnothing(group) || printstyled(io, "\n", group; bold = true)
    for e in formentries(h.form)
      e.group == group || continue
      print(io, "\n")
      showhelp(io, h.form, e, 2; value = true)
    end
  end
end

# The entries with the key and the forms that have them. Entries with the same texts are given once.
function holdersof(form::RecoForm, key::Symbol)
  found = Tuple{RecoForm, FormEntry}[]
  for e in formentries(form)
    haskeyof(e, key) && push!(found, (form, e))
    foreach(f -> append!(found, holdersof(f, key)), choiceforms(e))
  end
  return unique(((_, e),) -> description(e), found)
end
description(e::FormEntry) = (e.key, e.label, e.help, e.unit, e.limits, first.(e.choices))

# An entry with its texts, its choices and the settings that these have
function showhelp(io::IO, form::RecoForm, e::FormEntry, indent::Int; value::Bool, choices = "")
  print(io, " "^indent)
  printstyled(io, e.key; bold = true)
  value && print(io, " = ", valuetext(form, e))
  comment = [e.label == string(e.key) ? "" : e.label, isnothing(e.unit) ? "" : "in $(e.unit)"]
  text = join(filter(!isempty, comment), " ")
  isnothing(e.limits) || (text *= (isempty(text) ? "" : ", ") * "$(e.limits[1]) to $(e.limits[2])")
  isempty(choices) || (text *= (isempty(text) ? "" : ", ") * choices)
  isempty(text) || muted(io, "  # " * text)
  isnothing(e.help) || showtext(io, e.help, indent + 2)
  plain = [repr(name) for (name, value) in e.choices if !(value isa RecoForm)]
  isempty(plain) || showtext(io, "Choices: " * join(plain, ", "), indent + 2)
  nested = [(name, value) for (name, value) in e.choices if value isa RecoForm]
  for (name, f) in nested
    print(io, "\n", " "^(indent + 2), repr(name))
    isnothing(helptext(f)) || showtext(io, helptext(f), indent + 4)
    isempty(formentries(f)) ||
      showtext(io, "Settings: " * join((settingtext(f, n) for n in formentries(f)), ", "), indent + 4)
  end
  # The settings of the choices, with the names of the choices if a key has several meanings
  settings = [(name, f, n) for (name, f) in nested for n in formentries(f)]
  for (_, f, n) in unique(((_, _, n),) -> description(n), settings)
    same = [name for (name, _, other) in settings if description(other) == description(n)]
    several = any(((_, _, other),) -> other.key == n.key && description(other) != description(n), settings)
    print(io, "\n")
    showhelp(io, f, n, indent + 2; value = false, choices = several ? "with " * join(map(repr, same), ", ") : "")
  end
end

# The key of a setting with the value that its choice gives it
function settingtext(form::RecoForm, e::FormEntry)
  text = valuetext(form, e)
  startswith(text, "missing") && return "$(e.key) (required)"
  text in ("default", "nothing", "nothing (default)") && return string(e.key)
  return "$(e.key) = " * chopsuffix(text, " (default)")
end

# A text on lines of its own, broken at the width of the display, at most 100 characters
function showtext(io::IO, text::AbstractString, indent::Int)
  width = min(displaysize(io)[2], 100) - indent
  line = ""
  for word in split(text)
    if !isempty(line) && textwidth(line) + 1 + textwidth(word) > width
      muted(io, "\n" * " "^indent * line)
      line = ""
    end
    line = isempty(line) ? String(word) : line * " " * word
  end
  isempty(line) || muted(io, "\n" * " "^indent * line)
end
