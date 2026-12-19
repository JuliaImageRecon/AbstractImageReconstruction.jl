isdefined(@__MODULE__, :Radon) || include("../../literate/example/1_interface.jl") #hide
export AbstractDirectRadonReconstructionParameters, RadonFilteredBackprojectionParameters, RadonBackprojectionParameters, DirectRadonAlgorithm #hide

# # Direct Reconstruction
# To implement our direct reconstruction algorithms we need to define a few more methods and types. We will start by defining the parameters for the backprojection and for the filtered backprojection. Afterwards we can implement the algorithm itself.

# ## Defining parameters and processing steps
# For convenience we first introduce a new abstract type for the direct reconstruction parameters:
abstract type AbstractDirectRadonReconstructionParameters <: AbstractRadonReconstructionParameters end
# The backprojection parameters contain the angles of the views and the shape of the image:
@parameter struct RadonBackprojectionParameters <: AbstractDirectRadonReconstructionParameters
  angles::Vector{Float64}
  shape::NTuple{3, Int64}
end

# The filtered backprojection parameters also contain the window of the filter, `:ramlak` or `:hann`:
@parameter struct RadonFilteredBackprojectionParameters <: AbstractDirectRadonReconstructionParameters
  angles::Vector{Float64}
  shape::NTuple{3, Int64}
  window::Symbol = :ramlak

  @validate begin
    @assert window in (:ramlak, :hann) "window must be :ramlak or :hann"
  end
end
# Since we have defined no default values for the angles and the shape, they are required to be set by the user. A more advanced implementation would also allow for the geometry to be set.

# Next we implement the processing steps for both of our backprojection variants. The projector works on the data of
# one frame, so we reconstruct our time series frame by frame:
function (params::AbstractDirectRadonReconstructionParameters)(algoT::Type{<:AbstractDirectRadonAlgorithm}, data::AbstractArray{T, 4}) where {T}
  result = []
  for i = 1:size(data, 4)
    push!(result, params(algoT, data[:, :, :, i]))
  end
  return cat(result..., dims = 4)
end

# The back projection is the adjoint of the projector. It smears every measured value back along its ray:
function (params::RadonBackprojectionParameters)(::Type{<:AbstractDirectRadonAlgorithm}, data::AbstractArray{T, 3}) where {T}
  op = radonoperator(params.shape, params.angles, size(data, 1))
  return adjoint(op) * data
end

# The filtered back projection inverts the Radon transform of parallel beam data. With the projection `p(s, φ)` at
# detector position `s` and angle `φ`, the image is
# ```math
# f(\mathbf{x}) = \int_0^\pi (p(\cdot, φ) * h)(\mathbf{x} \cdot \mathbf{e}_φ) \, \mathrm{d}φ,
# ```
# where `h` is the ramp filter with frequency response `|ν|` and ``\mathbf{e}_φ`` the direction of the detector row.
# Band-limited to the sampling of the detector with cell size `Δu`, the ramp filter has the samples
# ```math
# h_0 = \frac{1}{4 Δu^2}, \quad h_k = -\frac{1}{π^2 k^2 Δu^2} \text{ for odd } k, \quad h_k = 0 \text{ for even } k \neq 0.
# ```
# This derivation is given in chapter 3 of A. C. Kak and M. Slaney, *Principles of Computerized Tomographic Imaging*.
# We convolve along the detector axis `u` in the frequency domain. Zero padding to at least twice the number of cells
# prevents the circular convolution from wrapping around, and the factor `Δu` turns the sum into the integral of the
# convolution. The Hann window multiplies the filter with ``(1 + \cos(2πν Δu))/2``, which smooths the result:
using FFTW
function rampfilter(nu::Int, du; window = :ramlak)
  n = nextpow(2, 2nu)
  h = zeros(n)
  h[1] = 1 / (4du^2)
  for k in 1:2:n÷2
    h[k + 1] = -1 / (π^2 * k^2 * du^2)
    h[n - k + 1] = h[k + 1]
  end
  filter = du .* real.(fft(h))
  if window == :hann
    filter .*= (1 .+ cos.(2π .* fftfreq(n))) ./ 2
  end
  return filter
end

# The integral over the angles becomes the back projection of the filtered data, scaled by the angle step `π / nviews`.
# With voxels and detector cells of size 1, the adjoint of the projector approximates this back projection; Joseph's
# method interpolates between neighboring voxels:
function (params::RadonFilteredBackprojectionParameters)(::Type{<:AbstractDirectRadonAlgorithm}, data::AbstractArray{T, 3}) where {T}
  nu = size(data, 1)
  filter = rampfilter(nu, 1.0; window = params.window)
  padded = zeros(T, length(filter), size(data, 2), size(data, 3))
  padded[1:nu, :, :] .= data
  filtered = T.(real.(ifft(fft(padded, 1) .* filter, 1))[1:nu, :, :])
  op = radonoperator(params.shape, params.angles, nu)
  return T(π / size(data, 3)) .* (adjoint(op) * filtered)
end

# ## Defining the algorithm
# An algorithm is written like a parameter struct: its fields are its steps and settings. We want our algorithm to accept any combination of our preprocessing and direct reconstruction parameters.
# We define the algorithm type using the `@reconstruction` macro:
@reconstruction struct DirectRadonAlgorithm{P <: AbstractRadonPreprocessingParameters, R <: AbstractDirectRadonReconstructionParameters} <: AbstractDirectRadonAlgorithm
  pre::P
  reco::R
end

# The macro generates:
# - The struct with one hidden field for the internals of the algorithm, such as the queue in which calls of `reconstruct` wait for their turn
# - A keyword constructor `DirectRadonAlgorithm(; pre, reco)` and a positional constructor `DirectRadonAlgorithm(pre, reco)`
# - The method `AbstractImageReconstruction.internals`, which returns the hidden field

# It's also possible to write algorithms without the macro, see [`AbstractImageReconstructionAlgorithm`](@ref).

# The reconstruction itself is the method `perform`. It passes the data through the steps and gives each step the type of the algorithm without its type parameters:
function AbstractImageReconstruction.perform(algo::DirectRadonAlgorithm, data::AbstractArray{T, 4}) where {T}
  sinograms = algo.pre(DirectRadonAlgorithm, data)
  return algo.reco(DirectRadonAlgorithm, sinograms)
end

# Our steps dispatch on `Type{<:AbstractDirectRadonAlgorithm}`, so `DirectRadonAlgorithm` selects the methods we defined above.
# Users call `reconstruct(algo, data)`, which waits until earlier calls on the same algorithm are done and then calls `perform`.
# A chain of steps like this one can also be defined as a parameter with the [`@chain`](@ref) macro.