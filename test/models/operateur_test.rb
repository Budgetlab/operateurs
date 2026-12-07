require "test_helper"

class OperateurTest < ActiveSupport::TestCase
  test "annees_saisissables renvoie N+1 à N-2" do
    assert_equal [2027, 2026, 2025, 2024], Operateur.annees_saisissables(Date.new(2026, 12, 2))
  end

  test "annees_affichees n'inclut N+1 qu'à partir du 30 septembre" do
    assert_equal [2026, 2025, 2024], Operateur.annees_affichees(Date.new(2026, 9, 29))
    assert_equal [2027, 2026, 2025, 2024], Operateur.annees_affichees(Date.new(2026, 9, 30))
  end

  test "operateur_en? et budget_vert_en?" do
    operateur = operateurs(:one)
    assert operateur.operateur_en?(2026)
    assert operateur.budget_vert_en?(2026)
    assert operateur.operateur_en?(2025)
    assert_not operateur.budget_vert_en?(2025)
    assert_not operateur.operateur_en?(2027)
    assert_not operateur.budget_vert_en?(2027)
  end

  test "appliquer_annees crée, met à jour et supprime les lignes des années modifiables" do
    operateur = operateurs(:one)
    operateur.appliquer_annees(
      { '2027' => { 'operateur' => 'true', 'budget_vert' => 'true' },
        '2026' => { 'operateur' => 'true', 'budget_vert' => 'false' },
        '2025' => { 'operateur' => 'false' } },
      [2027, 2026, 2025]
    )
    operateur.save!
    operateur.reload

    assert_equal [2027, 2026], operateur.operateur_annees.map(&:annee)
    assert operateur.budget_vert_en?(2027)
    assert_not operateur.budget_vert_en?(2026)
  end

  test "appliquer_annees ne touche pas les années hors fenêtre" do
    operateur = operateurs(:one)
    operateur.operateur_annees.create!(annee: 2020)
    operateur.appliquer_annees({}, [2027, 2026, 2025, 2024])
    operateur.save!

    assert_equal [2020], operateur.reload.operateur_annees.map(&:annee)
    assert operateur.annees?
  end

  test "supprimer_si_sans_annee! supprime la fiche quand plus aucune année n'existe" do
    operateur = operateurs(:one)
    assert_not operateur.supprimer_si_sans_annee!
    assert Operateur.exists?(operateur.id)

    operateur.operateur_annees.destroy_all
    assert operateur.supprimer_si_sans_annee!
    assert_not Operateur.exists?(operateur.id)
    assert_equal 0, OperateurProgramme.where(operateur_id: operateur.id).count
  end
end
