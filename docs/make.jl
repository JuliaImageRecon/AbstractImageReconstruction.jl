using Documenter, Literate, AbstractImageReconstruction, Observables
using Pkg.Artifacts

# Generate the pages. The files in `example` are the package of the tutorials: a line `#INSERT file` inserts one of them.
OUTPUT_BASE = joinpath(@__DIR__(), "src/generated")
INPUT_BASE = joinpath(@__DIR__(), "src/literate")
insertfiles(text) = replace(text, r"^#INSERT (.*)$"m => line -> read(joinpath(INPUT_BASE, "example", split(line)[2]), String))
for dir in ("tutorials", "howto")
    for file in filter(f -> endswith(f, ".jl"), readdir(joinpath(INPUT_BASE, dir)))
        Literate.markdown(joinpath(INPUT_BASE, dir, file), joinpath(OUTPUT_BASE, dir); preprocess = insertfiles)
    end
end

makedocs(
    format = Documenter.HTML(;
        prettyurls=get(ENV, "CI", "false") == "true",
        canonical="https://JuliaImageRecon.github.io/AbstractImageReconstruction.jl/stable",
        assets=String[],
        collapselevel=1,
    ),
    repo="https://github.com/JuliaImageRecon/AbstractImageReconstruction.jl/blob/{commit}{path}#{line}",
    modules = [AbstractImageReconstruction],
    sitename = "AbstractImageReconstruction.jl",
    authors = "Niklas Hackelberg, Tobias Knopp",
    pages = [
        "Home" => "index.md",
        "Getting Started" => "generated/tutorials/getting_started.md",
        "Tutorials" => Any[
            "Build a Reconstruction Package" => "generated/tutorials/direct.md",
            "Add an Iterative Algorithm" => "generated/tutorials/iterative.md",
            "Configure Reconstructions with Plans" => "generated/tutorials/plans.md",
            "Offer Reconstructions as Forms" => "generated/tutorials/forms.md",
            "Reconstruct Online" => "generated/tutorials/online.md",
        ],
        "How-To Guides" => Any[
            "Reconstruct by Name" => "generated/howto/by_name.md",
            "Algorithms" => Any[
                "Validate and Compute State" => "generated/howto/constructors.md",
                "Run Several Tasks" => "generated/howto/multi_threading.md",
                "Cache Results" => "generated/howto/caching.md",
            ],
            "Plans" => Any[
                "Set Properties" => "generated/howto/setting.md",
                "Observe and Link Properties" => "generated/howto/observing.md",
                "Sweep Parameters" => "generated/howto/sweeps.md",
            ],
            "Forms" => Any[
                "Define a Form" => "generated/howto/forms.md",
                "Show a Form in a Frontend" => "generated/howto/frontend.md",
            ],
            "Files" => Any[
                "Register Plans and Forms" => "generated/howto/registering.md",
                "Save and Load Plans" => "generated/howto/saving.md",
            ],
        ],
        "Explanation" => Any[
            "Forms, Plans and Algorithms" => "explanation/layers.md",
        ],
        "Reference" => Any[
            "Forms" => "reference/forms.md",
            "Plans" => "reference/plans.md",
            "Algorithms and Running" => "reference/algorithms.md",
            "Macros" => "reference/macros.md",
            "Caching" => "reference/caching.md",
            "Modalities and Files" => "reference/modalities.md",
        ],
    ],
    pagesonly = true,
    checkdocs = :none,
    doctest   = false,
    doctestfilters = [r"(\d*)\.(\d{4})\d+"]
    )

deploydocs(repo   = "github.com/JuliaImageRecon/AbstractImageReconstruction.jl.git", push_preview = true)
