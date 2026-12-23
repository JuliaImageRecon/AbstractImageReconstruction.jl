export PlanError
"""
    PlanError <: Exception

Error in setting, linking, deriving or building a property of a [`RecoPlan`](@ref), or in a path or keyword that names
one. A frontend can show it at the input of the property.

# Fields

- `path::String`: path of the property from the root plan, as [`pathto`](@ref) gives it. For an invalid path or
  keyword, the path up to and including the first part that does not exist. For an error in building, the path of the
  plan that failed.
- `cause`: the exception that caused the error, or a message.
- `names::Vector{String}`: the names involved, depending on the error: the names available where a path or keyword
  does not exist (similar names first), the paths of the sources of a link, or the required properties without value.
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
    if !isempty(err.names)
      print(io, "(involving ", join(map(n -> "`$n`", err.names), ", "), ") ")
    end
    showerror(io, err.cause)
  else
    print(io, err.cause)
  end
end
