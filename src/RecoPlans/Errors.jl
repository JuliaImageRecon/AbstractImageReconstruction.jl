export PlanError, PlanErrors
"""
    PlanError <: Exception

Error in setting, linking, deriving or building a property of a [`RecoPlan`](@ref), or in a path or keyword that names
one. A frontend can show it at the input of the property.

# Fields

- `path::String`: path of the property from the root plan, as [`pathto`](@ref) gives it. For an invalid path or
  keyword, the path up to and including the first part that does not exist. For an error in building, the path of the
  plan that failed, or of the property if the error concerns only one.
- `cause`: the exception that caused the error, or a message.
- `names::Vector{String}`: the names involved, depending on the error: the names available where a path or keyword
  does not exist (similar names first), the paths of the sources of a link, or the paths of the properties that a failed
  check in building involves.
"""
struct PlanError <: Exception
  path::String
  cause::Any
  names::Vector{String}
end
PlanError(path::AbstractString, cause) = PlanError(String(path), cause, String[])

function Base.showerror(io::IO, err::PlanError)
  print(io, "PlanError")
  isempty(err.path) || print(io, " at `", err.path, "`")
  print(io, ": ")
  if err.cause isa Exception
    print(io, involvedtext(err))
    showerror(io, err.cause)
  else
    print(io, err.cause)
  end
end
involvedtext(err::PlanError) =
  isempty(err.names) ? "" : "(involving " * join(map(n -> "`$n`", err.names), ", ") * ") "

"""
    PlanErrors <: Exception

All errors found in building a [`RecoPlan`](@ref) with [`build`](@ref) or in setting its properties with
[`setAll!`](@ref), as [`PlanError`](@ref)s in the field `errors`. A frontend can show each one at the input of its
property.
"""
struct PlanErrors <: Exception
  errors::Vector{PlanError}
end

function Base.showerror(io::IO, err::PlanErrors)
  length(err.errors) == 1 && return showerror(io, only(err.errors))
  print(io, "PlanErrors: ", length(err.errors), " errors in the plan")
  for e in err.errors
    print(io, "\n  ")
    isempty(e.path) || print(io, "`", e.path, "`: ")
    e.cause isa Exception && print(io, involvedtext(e))
    print(io, replace(causetext(e.cause), "\n" => "\n    "))
  end
end
