using Documenter, Literate, AbstractImageReconstruction, Observables
using Pkg.Artifacts

# Generate examples
OUTPUT_BASE = joinpath(@__DIR__(), "src/generated")
INPUT_BASE = joinpath(@__DIR__(), "src/literate")
for (_, dirs, _) in walkdir(INPUT_BASE)
    for dir in dirs
        OUTPUT = joinpath(OUTPUT_BASE, dir)
        INPUT = joinpath(INPUT_BASE, dir)
        for file in filter(f -> endswith(f, ".jl"), readdir(INPUT))
            Literate.markdown(joinpath(INPUT, file), OUTPUT)
        end
    end
end

makedocs(
    format = Documenter.HTML(;
        prettyurls=get(ENV, "CI", "false") == "true",
        canonical="https://github.com/JuliaImageRecon/AbstractImageReconstruction.jl",
        assets=String[],
        collapselevel=1,
    ),
    repo="https://github.com/JuliaImageRecon/AbstractImageReconstruction.jl/blob/{commit}{path}#{line}",
    modules = [AbstractImageReconstruction],
    sitename = "AbstractImageReconstruction.jl",
    authors = "Niklas Hackelberg, Tobias Knopp",
    pages = [
        "Home" => "index.md",
        "Tutorials" => Any[
            "Example Package" => "example_intro.md",
            "Radon Data" => "generated/example/0_radon_data.md",
            "Interface" => "generated/example/1_interface.md",
            "Direct Reconstruction" => "generated/example/2_direct.md",
            "Direct Reconstruction Result" => "generated/example/3_direct_result.md",
            "Iterative Reconstruction" => "generated/example/4_iterative.md",
            "Iterative Reconstruction Result" => "generated/example/5_iterative_result.md",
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
