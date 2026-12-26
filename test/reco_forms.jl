@testset "RecoForms" begin
  plan = pt_twostep()
  form = RecoForm(plan, "twostep", [FormEntry(:iterations, "first.solver.iterations"; limits = (1, 20)),
                                    FormEntry(:averages, "first.pre.numAverages"; help = "Averages of the first step")])
  @testset "Values" begin
    form[:iterations] = 5
    @test plan.first.solver.iterations == 5
    @test form[:iterations] == 5
    @test_throws ArgumentError form[:iterations] = 21
    @test_throws ArgumentError form[:iteration] = 2
    @test_throws PlanError form[:iterations] = 2.5
    @test form[:iterations] == 5
    @test AIR.helptext(form, form.entries[2]) == "Averages of the first step"
    @test AIR.helptext(form, form.entries[1]) == fielddoc(plan, "first.solver.iterations")
  end

  @testset "Construction" begin
    @test_throws PlanError RecoForm(plan, "twostep", [FormEntry(:a, "first.a")])
    @test_throws ArgumentError RecoForm(plan, "twostep", [FormEntry(:a, "first"), FormEntry(:a, "second")])
    # Without entries, the form has the plain values that are set
    everything = RecoForm(plan, "twostep")
    @test everything[:first_solver_iterations] == plan.first.solver.iterations
    @test everything[:scale] == plan.scale && everything[:first_scale] == plan.first.scale
  end

  @testset "Settings" begin
    saved = AIR.settings(form)
    form[:iterations] = 1
    @test AIR.apply!(form, [saved; "first.old" => 1]) == ["first.old"]
    @test form[:iterations] == 5
    # The name occurs in both steps, so it is nested
    @test occursin("first = (; solver = (; iterations = 5))", AIR.script(form))
  end
end
