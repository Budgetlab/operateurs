require "test_helper"

class OrganismeImportTest < ActiveSupport::TestCase
  ENTETES = ['Nom', 'Siren', 'Acronyme', 'État', 'Commentaire', 'Textes institutifs', 'Date dissolution',
             'Contrôleur Référent OPERA', 'Ministère tutelle', 'Opérateur 2026', 'Opérateur 2027',
             'Programme chef file', 'Appartenance catégorie opérateurs', 'Nom catégorie'].freeze

  setup do
    organismes(:one).update!(siren: '180046187', commentaire: 'Non renseigné', date_dissolution: Date.new(2020, 1, 1))
  end

  test "met à jour l'organisme retrouvé par son siren" do
    resultat = importer(['Nouveau nom', '180 046 187', 'NN', 'Actif', 'Non renseigné', 'Décret 2012 ', 'N/A',
                         'admin', 'Aucun', 'Oui', 'Non', '1', 'Non', 'N/A'])
    organisme = organismes(:one).reload

    assert_equal 1, resultat[:mis_a_jour]
    assert_equal 'Nouveau nom', organisme.nom
    # texte repris tel quel, espaces compris
    assert_equal 'Décret 2012 ', organisme.texte_institutif
    # « Non renseigné » ne remplace pas le texte « Non renseigné » déjà en base
    assert_equal 'Non renseigné', organisme.commentaire
    # « N/A » conserve la valeur existante
    assert_equal Date.new(2020, 1, 1), organisme.date_dissolution
    # « Aucun » vide le ministère de tutelle
    assert_nil organisme.ministere_id
    # années opérateur du fichier : 2026 Oui, 2027 Non, 2025 (absente du fichier) conservée
    assert organisme.operateur.operateur_en?(2026)
    assert_not organisme.operateur.operateur_en?(2027)
    assert organisme.operateur.operateur_en?(2025)
  end

  test "crée l'organisme dont le siren n'existe pas, et ne supprime pas les absents" do
    assert_difference -> { Organisme.count }, 1 do
      resultat = importer(['Organisme créé', '999888777', 'OC', 'Actif', 'Non renseigné', 'Loi', 'N/A',
                           'admin', 'Aucun', 'Non', 'Non', 'N/A', 'Non', 'N/A'])
      assert_equal 1, resultat[:crees]
      assert_equal Organisme.count - 1, resultat[:absents]
    end
    organisme = Organisme.find_by!(siren: '999888777')
    assert_equal users(:one), organisme.controleur
    assert_nil organisme.operateur
  end

  test "un opérateur sur aucune année n'a plus de fiche opérateur" do
    organismes(:one).operateur.operateur_annees.where.not(annee: [2026, 2027]).destroy_all
    importer(['Un', '180046187', 'U', 'Actif', 'Non renseigné', 'Loi', 'N/A', 'admin', 'Aucun', 'Non', 'Non', '1', 'Non', 'N/A'])
    assert_nil organismes(:one).reload.operateur
  end

  test "refuse un fichier sans colonnes Nom et Siren" do
    assert_raises(ArgumentError) { OrganismeImport.call(fichier_xlsx([%w[Organisme Code], %w[A 1]])) }
  end

  private

  def importer(ligne)
    resultat = OrganismeImport.call(fichier_xlsx([ENTETES, ligne]))
    assert_empty resultat[:erreurs]
    resultat
  end

  def fichier_xlsx(lignes)
    package = Axlsx::Package.new
    package.workbook.add_worksheet { |sheet| lignes.each { |ligne| sheet.add_row ligne, types: Array.new(ligne.size, :string) } }
    fichier = Tempfile.new(['organismes', '.xlsx'])
    package.serialize(fichier.path)
    fichier
  end
end
