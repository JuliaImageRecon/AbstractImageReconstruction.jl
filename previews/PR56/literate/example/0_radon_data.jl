# # Radon Data

# In this example we set up our Radon data with [CTOperators.jl](https://github.com/JuliaImageRecon/CTOperators.jl) and
# ImagePhantoms.jl. We start with a 2D image and its sinogram and continue with a time series of 3D images and their
# sinograms.

# ## Background
# The Radon transform is an integral transform that projects the values of a function (or a phantom) along straight lines onto a detector.
# These projections are recorded for a number of different angles and form the so-called sinogram. The Radon transform and its adjoint form the mathematical basis
# for computed tomography (CT) and other imaging modalities such as single photon emission computed tomography (SPECT) and positron emission tomography (PET).

# ## Simulating a 2D phantom
# We use a Shepp-Logan phantom, a standard test image for medical imaging that consists of ellipses with different
# intensities. CTOperators describes the image as a grid of voxels of size 1, centered at the origin. A 2D grid is a
# single slice. ImagePhantoms.jl samples the phantom at the coordinates of the voxel centers, here with 2 × 2 points
# per pixel:
using CTOperators, ImagePhantoms
using Tomograms: axiscoords
N = 64
image_grid = GridGeometry((N, N); center = (0, 0))
image = Float32.(phantom(axiscoords(image_grid, 1), axiscoords(image_grid, 2), shepp_logan(SheppLoganToft(); fovs = (N, N)), 2))
size(image)

# A parallel beam scan measures line integrals along parallel rays from many directions. Since a ray and the ray in the
# opposite direction measure the same line integral, half a turn suffices. A detector row of 96 cells of size 1 covers
# the diagonal of the image, and a single detector row (`nv = 1`) lies in the plane of the slice:
angles = collect(range(0, π, 91)[1:90])
geometry = parallel_beam(; angles, nu = 96, nv = 1, du = 1.0)

# The projector computes the line integrals with Joseph's method. Applied to the image, it returns the data of all views
# as an array of size `(nu, nv, nviews)`:
op = JosephProjector(image_grid, geometry)
sinogram = op * image
size(sinogram)

# To visualize our progress so far, we will use CairoMakie.jl and a small helper function that shows an image with a
# colorbar. Further keyword arguments, such as `colorrange`, are passed to the heatmap:
using CairoMakie
function plot_image(figPos, img; title = "", width = 150, height = 150, kwargs...)
  ax = CairoMakie.Axis(figPos[1, 1]; yreversed=true, title, width, height)
  hidedecorations!(ax)
  hm = heatmap!(ax, img; kwargs...)
  Colorbar(figPos[1, 2], hm)
end

# The figure shows the phantom and its sinogram, with the detector position along the horizontal axis and the views
# along the vertical axis. Every point of the phantom traces a sine curve in the sinogram.
fig = Figure()
plot_image(fig[1,1], image, title = "Image")
plot_image(fig[1,2], sinogram[:, 1, :], title = "Sinogram")
resize_to_layout!(fig)
fig

# ## Simulating a 3D phantom
# A parallel beam with `nv` detector rows projects a 3D image of `nz = nv` slices at once: each ray stays in its slice.
# For that we need a 3D Shepp-Logan phantom. First we retrieve the parameters of the ellipsoids of the Shepp-Logan phantom:
shape = (32, 32, 32)
params = map(collect, ellipsoid_parameters(; fovs = shape));

# We then set the intensities of the ellipsoids to the values of the 2D phantom:
toft_settings = [1.0, -0.8, -0.2, -0.2, 0.1, 0.1, 0.1, 0.1, 0.1, 0.1]
for idx in eachindex(toft_settings)
  params[idx][10] = toft_settings[idx]
end

# Finally, we create the 3D Shepp-Logan phantom by sampling it at the voxel centers of a 3D grid:
ob = ellipsoid(map(Tuple, params))
grid = GridGeometry(shape; center = (0, 0, 0))
image = Float32.(phantom(axiscoords(grid, 1), axiscoords(grid, 2), axiscoords(grid, 3), ob, 2))
size(image)

# Now we can compute the 3D data of our phantom with 48 views and a detector of 48 × 32 cells:
angles = collect(range(0, π, 49)[1:48])
op = JosephProjector(grid, parallel_beam(; angles, nu = 48, nv = shape[3], du = 1.0, dv = 1.0))
sinogram = op * image
size(sinogram)

# The figure shows two slices through the phantom along the `z` axis (top row) and two slices across it together with
# the sinograms of the same slices: the sinogram of slice `z` is the data of detector row `z`.
fig = Figure()
plot_image(fig[1,1], image[13,:,:], title = "Slice YZ at x=13")
plot_image(fig[1,2], image[:,20,:], title = "Slice XZ at y=20")
plot_image(fig[2,1], image[:, :, 12], title = "Slice XY at z=12")
plot_image(fig[2,2], sinogram[:, 12, :], title = "Sinogram at z=12")
plot_image(fig[3,1], image[:, :, 8], title = "Slice XY at z=8")
plot_image(fig[3,2], sinogram[:, 8, :], title = "Sinogram at z=8")
resize_to_layout!(fig)
fig

# ## Simulating a time series of 3D phantoms
# Lastly, we add a time dimension to our 3D phantom. For our example, we increase the intensity of the third ellipsoid
# in every time step or frame. The data of all frames has the layout `(nu, nv, nviews, frames)`:
images = similar(image, size(image)..., 5)
sinograms = similar(sinogram, size(sinogram)..., 5)
for (i, intensity) in enumerate(range(params[3][end], 0.3, 5))
  params[3][end] = intensity
  local ob = ellipsoid(map(Tuple, params))
  images[:, :, :, i] = phantom(axiscoords(grid, 1), axiscoords(grid, 2), axiscoords(grid, 3), ob, 2)
  sinograms[:, :, :, i] = op * images[:, :, :, i]
end
size(sinograms)

# Each row of the figure shows one frame: slice `z = 12` of the phantom and its sinogram. From frame to frame, the left
# one of the two dark ellipses becomes brighter, and the sinogram changes along the sine curves of its edges.
fig = Figure()
for i = 1:5
  plot_image(fig[i,1], images[:, :, 12, i])
  plot_image(fig[i,2], sinograms[:, 12, :, i])
end
resize_to_layout!(fig)
fig

# The goal of our reconstruction package is now to recover an approximation of the time-series 3D phantoms from a given time-series of sinograms.
# In the next section we will introduce our type hierarchies and explore the API of AbstractImageReconstruction.jl.
