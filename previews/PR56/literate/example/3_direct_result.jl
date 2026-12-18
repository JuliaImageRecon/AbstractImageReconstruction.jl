include("../../literate/example/example_include_all.jl") #hide

# # Direct Reconstruction Result
# Now that we have implemented our direct reconstruction algorithm, we can use it to reconstruct for example the first three images of our time series.
# We first prepare our parameters:
pre = RadonPreprocessingParameters(frames = collect(1:3))
back_reco = RadonBackprojectionParameters(; angles, shape)
filter_reco = RadonFilteredBackprojectionParameters(; angles, shape)
hann_reco = RadonFilteredBackprojectionParameters(; angles, shape, window = :hann);

# Then we can construct the algorithms:
algo_back = DirectRadonAlgorithm(; pre, reco = back_reco)
algo_filter = DirectRadonAlgorithm(; pre, reco = filter_reco)
algo_hann = DirectRadonAlgorithm(; pre, reco = hann_reco);

# And apply them to our sinograms:
imag_back = reconstruct(algo_back, sinograms)
imag_filter = reconstruct(algo_filter, sinograms)
imag_hann = reconstruct(algo_hann, sinograms);

# The relative error `‖x - x_true‖ / ‖x_true‖` of the filtered back projections to the phantoms of the three frames:
using LinearAlgebra
relerror(x, x_true) = norm(x - x_true) / norm(x_true)
(ramlak = relerror(imag_filter, images[:, :, :, 1:3]), hann = relerror(imag_hann, images[:, :, :, 1:3]))

# Each row of the figure shows one frame at slice `z = 12`: the phantom, the sinogram, the back projection, and the
# filtered back projections with the Ram-Lak and the Hann window. The phantom and the filtered back projections share
# the color range from 0 to 1. The back projection is blurred and has its own scale. In the filtered back projections,
# the large regions have about the intensity of the phantom, while the thin bright skull comes out darker because its
# edges are blurred. The Hann window blurs more: its skull is darker and wider. The relative errors above come mostly
# from these blurred edges, and the error of the Hann window is the larger one.
fig = Figure()
titles = ["Phantom", "Sinogram", "Back projection", "FBP, Ram-Lak", "FBP, Hann"]
for i = 1:3
  for (j, img) in enumerate((images[:, :, 12, i], sinograms[:, 12, :, i], imag_back[:, :, 12, i],
                             imag_filter[:, :, 12, i], imag_hann[:, :, 12, i]))
    colorrange = j in (1, 4, 5) ? (0, 1) : extrema(img)
    plot_image(fig[i, j], img; title = i == 1 ? titles[j] : "", colorrange)
  end
end
resize_to_layout!(fig)
fig

# To add new functionality to our direct reconstruction algorithm, we can simply add new preprocessing or reconstruction parameters and implement the according processing steps. This way we can easily extend our algorithm to support new features.
# We can also define our own file format to store the results of our reconstruction algorithms or dispatch our preprocessing on files and pass files instead of the sinograms directly.

# The way we use the algorithms here requires the user to construct the algorithm again for each changed parameter. After we implement the more complex iterative reconstructions, we will take a look at how to make this process more manageable.