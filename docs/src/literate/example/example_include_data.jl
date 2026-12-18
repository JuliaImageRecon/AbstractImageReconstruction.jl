using CTOperators, ImagePhantoms, CairoMakie, AbstractImageReconstruction, RegularizedLeastSquares, LinearOperatorCollection
using Tomograms: axiscoords
using .OurRadonReco
function plot_image(figPos, img; title = "", width = 150, height = 150, kwargs...)
  ax = CairoMakie.Axis(figPos[1, 1]; yreversed=true, title, width, height)
  hidedecorations!(ax)
  hm = heatmap!(ax, img; kwargs...)
  Colorbar(figPos[1, 2], hm)
end

isDataDefined = @isdefined sinograms
angles, shape, sinograms, images = isDataDefined ? (angles, shape, sinograms, images) : begin
  angles = collect(range(0, π, 49)[1:48])
  shape = (32, 32, 32)
  params = map(collect, ellipsoid_parameters(; fovs = shape))
  toft_settings = [1.0, -0.8, -0.2, -0.2, 0.1, 0.1, 0.1, 0.1, 0.1, 0.1]
  for idx in eachindex(toft_settings)
    params[idx][10] = toft_settings[idx]
  end
  grid = GridGeometry(shape; center = (0, 0, 0))
  op = JosephProjector(grid, parallel_beam(; angles, nu = 48, nv = shape[3], du = 1.0, dv = 1.0))
  images = zeros(Float32, shape..., 5)
  sinograms = zeros(Float32, 48, shape[3], length(angles), 5)
  for (i, intensity) in enumerate(range(params[3][end], 0.3, 5))
    params[3][end] = intensity
    local ob = ellipsoid(map(Tuple, params))
    images[:, :, :, i] = phantom(axiscoords(grid, 1), axiscoords(grid, 2), axiscoords(grid, 3), ob, 2)
    sinograms[:, :, :, i] = op * images[:, :, :, i]
  end
  (angles, shape, sinograms, images)
end
nothing
