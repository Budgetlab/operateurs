require "test_helper"

class OperateurAnneeTest < ActiveSupport::TestCase
  test "le budget vert est forcé à false avant 2026" do
    ligne = OperateurAnnee.create!(operateur: operateurs(:two), annee: 2025, budget_vert: true)
    assert_equal false, ligne.budget_vert
  end

  test "le budget vert est conservé à partir de 2026" do
    ligne = OperateurAnnee.create!(operateur: operateurs(:two), annee: 2027, budget_vert: true)
    assert ligne.budget_vert
  end

  test "une seule ligne par opérateur et par année" do
    doublon = OperateurAnnee.new(operateur: operateurs(:one), annee: 2026)
    assert_not doublon.valid?
  end

  test "import_budget_vert met à Oui les organismes listés sans toucher aux autres" do
    organismes(:one).update!(siren: '180046187')
    organismes(:two).update!(siren: '012345678')
    sans_fiche = organismes(:one).dup.tap { |organisme| organisme.update!(siren: '111222333', nom: 'Sans fiche') }
    operateurs(:two).operateur_annees.create!(annee: 2026, budget_vert: true)
    operateurs(:one).operateur_annees.find_by(annee: 2026).update!(budget_vert: false)

    fichier = fichier_xlsx([%w[Nom Siren Année],
                            ['Un', 180046187, 2026],
                            ['Inconnu', '999 999 999', 2026],
                            ['Sans fiche', sans_fiche.siren, 2026],
                            ['Deux', '012 345 678', 2027]])
    resultats = OperateurAnnee.import_budget_vert(fichier, 2026).index_by { |r| r[:annee] }

    # listé et déjà opérateur 2026 : passe à Oui
    assert operateurs(:one).reload.budget_vert_en?(2026)
    assert_equal 1, resultats[2026][:oui]
    # absent du fichier : inchangé (reste à Oui)
    assert operateurs(:two).reload.budget_vert_en?(2026)
    # listé mais pas opérateur 2027 : ajouté comme opérateur avec budget vert
    assert operateurs(:two).operateur_en?(2027)
    assert operateurs(:two).budget_vert_en?(2027)
    assert_equal 1, resultats[2027][:ajoutes].size
    # sans fiche opérateur et siren inconnu : signalés
    assert_equal ['Sans fiche (111222333)'], resultats[2026][:sans_fiche_operateur]
    assert_equal ['999999999'], resultats[2026][:sirens_inconnus]
  end

  test "import_budget_vert utilise l'année du formulaire sans colonne Année" do
    organismes(:one).update!(siren: '180046187')
    operateurs(:one).operateur_annees.find_by(annee: 2026).update!(budget_vert: false)

    resultats = OperateurAnnee.import_budget_vert(fichier_xlsx([%w[Siren], ['180046187']]), 2026)

    assert_equal [2026], resultats.map { |r| r[:annee] }
    assert operateurs(:one).reload.budget_vert_en?(2026)
  end

  test "import_budget_vert refuse une année avant 2026 et un fichier sans Siren" do
    assert_raises(ArgumentError) { OperateurAnnee.import_budget_vert(fichier_xlsx([%w[Siren], ['180046187']]), 2025) }
    assert_raises(ArgumentError) { OperateurAnnee.import_budget_vert(fichier_xlsx([%w[Nom], ['Un']]), 2026) }
  end

  test "dupliquer_annee recopie les opérateurs de N en N+1 avec budget vert à Non" do
    assert_equal 1, OperateurAnnee.dupliquer_annee(2026, 2027)
    ligne = operateurs(:one).operateur_annees.find_by(annee: 2027)
    assert ligne
    assert_not ligne.budget_vert
  end

  test "dupliquer_annee refuse si l'année cible a déjà des opérateurs ou si la source est vide" do
    assert_raises(ArgumentError) { OperateurAnnee.dupliquer_annee(2025, 2026) }
    assert_raises(ArgumentError) { OperateurAnnee.dupliquer_annee(2030, 2031) }
  end

  private

  def fichier_xlsx(lignes)
    package = Axlsx::Package.new
    package.workbook.add_worksheet { |sheet| lignes.each { |ligne| sheet.add_row ligne } }
    fichier = Tempfile.new(['budget_vert', '.xlsx'])
    package.serialize(fichier.path)
    fichier
  end
end
