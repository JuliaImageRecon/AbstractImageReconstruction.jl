export AbstractDirectRadonReconstructionParameters, RadonFilteredBackprojectionParameters, RadonBackprojectionParameters, DirectRadonAlgorithm #hide

# ## Writing the back projections
# The package has two direct reconstructions. The back projection needs the angles of the views and the number of voxels.
# The filtered back projection also has a window for its filter:
abstract type AbstractDirectRadonReconstructionParameters <: AbstractRadonReconstructionParameters end
@parameter struct RadonBackprojectionParameters <: AbstractDirectRadonReconstructionParameters
  angles::Vector{Float64}
  shape::NTuple{3, Int64}
end
@parameter struct RadonFilteredBackprojectionParameters <: AbstractDirectRadonReconstructionParameters
  angles::Vector{Float64}
  shape::NTuple{3, Int64}
  window::Symbol = :ramlak

  @validate begin
    @assert window in (:ramlak, :hann) "window must be :ramlak or :hann"
  end
end
nothing #hide

# Both reconstruct frame by frame, which is one method for their common type:
function (params::AbstractDirectRadonReconstructionParameters)(algoT::Type{<:AbstractDirectRadonAlgorithm}, data::AbstractArray{T, 4}) where {T}
  return stack(frame -> params(algoT, frame), eachslice(data; dims = 4))
end
nothing #hide

# The back projection is the adjoint of the projector. It adds every measured value to the voxels along its ray:
function (params::RadonBackprojectionParameters)(::Type{<:AbstractDirectRadonAlgorithm}, data::AbstractArray{T, 3}) where {T}
  op = radonoperator(params.shape, params.angles, size(data, 1))
  return adjoint(op) * data
end
nothing #hide

# The filtered back projection inverts the Radon transform. With the projection `p(s, φ)` at the detector position `s` and
# the angle `φ`, the image is
# ```math
# f(\mathbf{x}) = \int_0^\pi (p(\cdot, φ) * h)(\mathbf{x} \cdot \mathbf{e}_φ) \, \mathrm{d}φ,
# ```
# where `h` is the ramp filter with the frequency response `|ν|` and ``\mathbf{e}_φ`` the direction of the detector row.
# For detector cells of size `Δu`, the filter has the samples
# ```math
# h_0 = \frac{1}{4 Δu^2}, \quad h_k = -\frac{1}{π^2 k^2 Δu^2} \text{ for odd } k, \quad h_k = 0 \text{ for even } k \neq 0.
# ```
# The derivation is in chapter 3 of A. C. Kak and M. Slaney, *Principles of Computerized Tomographic Imaging*. The Hann
# window multiplies the filter with ``(1 + \cos(2πν Δu))/2``, which gives a smoother image:
using FFTL
function rampfilter(nu::Int, du; window = :ramlak)
  n = nextpow(2, 2nu) # zero padding, so that the ends of a row do not affect each other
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
nothing #hide

# The integral over the angles becomes a back projection, scaled with the angle between two views:
function (params::RadonFilteredBackprojectionParameters)(::Type{<:AbstractDirectRadonAlgorithm}, data::AbstractArray{T, 3}) where {T}
  nu = size(data, 1)
  filter = rampfilter(nu, 1.0; window = params.window)
  padded = zeros(T, length(filter), size(data, 2), size(data, 3))
  padded[1:nu, :, :] .= data
  filtered = T.(real.(ifft(fft(padded, 1) .* filter, 1))[1:nu, :, :])
  op = radonoperator(params.shape, params.angles, nu)
  return T(π / size(data, 3)) .* (adjoint(op) * filtered)
end
nothing #hide

# ## Writing the algorithm
# The fields of an algorithm are its steps. The macro [`@reconstruction`](@ref) defines the struct with its constructors.
# The abstract types of the fields allow any combination of a preprocessing and a direct reconstruction:
@reconstruction struct DirectRadonAlgorithm{P <: AbstractRadonPreprocessingParameters, R <: AbstractDirectRadonReconstructionParameters} <: AbstractDirectRadonAlgorithm
  pre::P
  reco::R
end
nothing #hide

# The method `perform` is the reconstruction. It calls the steps with the type of the algorithm:
function AbstractImageReconstruction.perform(algo::DirectRadonAlgorithm, data::AbstractArray{T, 4}) where {T}
  sinograms = algo.pre(DirectRadonAlgorithm, data)
  return algo.reco(DirectRadonAlgorithm, sinograms)
end
nothing #hide
