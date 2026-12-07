# frozen_string_literal: true

# Import du fichier « Liste_organismes.xlsx » (export de la liste des organismes).
# Sert à recharger une base (prod -> local, restauration) :
# - les organismes sont retrouvés par leur Siren (par leur nom s'ils n'en ont pas),
# - les organismes existants sont mis à jour, ceux qui n'existent pas sont créés,
# - aucun organisme absent du fichier n'est supprimé.
# Les colonnes dépendant de l'année (Opérateur AAAA, CIASSP AAAA, ODAL/ODAC AAAA...) sont lues
# quelle que soit l'année de l'export. Les colonnes « Soumis au budget vert AAAA » sont facultatives.
# Une référence introuvable en base (contrôleur, ministère, programme...) n'efface pas la valeur
# existante : elle est signalée dans les avertissements.
class OrganismeImport
  VIDES_TEXTE = ['', 'Non renseigné', 'N/A'].freeze
  VIDES_LISTE = (VIDES_TEXTE + ['Aucun']).freeze
  MAX_DETAILS = 10

  attr_reader :resultat

  def self.call(file)
    new(file).call
  end

  def initialize(file)
    @file = file
    @resultat = { crees: 0, mis_a_jour: 0, inchanges: 0, erreurs: [], avertissements: [], absents: 0 }
  end

  def call
    lire_fichier
    charger_references
    ActiveRecord::Base.transaction do
      organismes = @lignes.filter_map { |ligne| importer_organisme(ligne) }
      @organismes_par_nom = Organisme.pluck(:nom, :id).to_h { |nom, id| [cle_nom(nom), id] }
      organismes.each do |organisme, ligne|
        importer_co_tutelles(organisme, ligne)
        importer_rattachements(organisme, ligne)
        importer_operateur(organisme, ligne)
      end
      @resultat[:absents] = Organisme.where.not(id: organismes.map { |organisme, _| organisme.id }).count
    end
    @resultat
  end

  private

  # --- Lecture -------------------------------------------------------------

  def lire_fichier
    sheet = Roo::Spreadsheet.open(@file.path, extension: :xlsx)
    entetes = sheet.row(1).map { |entete| entete.to_s.strip.unicode_normalize(:nfc) }
    raise ArgumentError, 'Colonnes « Nom » et « Siren » introuvables : ce fichier ne vient pas de l\'export de la liste des organismes.' unless (%w[Nom Siren] - entetes).empty?

    @lignes = (2..(sheet.last_row || 1)).filter_map do |numero|
      valeurs = sheet.row(numero)
      next if valeurs.compact.empty?

      entetes.zip(valeurs).to_h.merge('_ligne' => numero)
    end
    raise ArgumentError, 'Aucun organisme dans le fichier.' if @lignes.empty?

    # Colonnes par année, de la plus récente à la plus ancienne (CIASSP 2026, CIASSP 2025 -> ciassp_n, ciassp_n1)
    @colonnes_annees = %w[CIASSP ODAL ODAC].to_h do |prefixe|
      [prefixe, entetes.filter_map { |entete| entete if entete.match?(/\A#{prefixe} \d{4}\z/) }.sort.reverse]
    end
    @annees_operateur = entetes.filter_map { |entete| entete[/\AOpérateur (\d{4})\z/, 1]&.to_i }
    @annees_budget_vert = entetes.filter_map { |entete| entete[/\ASoumis au budget vert (\d{4})\z/, 1]&.to_i }
  end

  def charger_references
    @users = User.pluck(:nom, :id).to_h
    @ministeres = Ministere.pluck(:nom, :id).to_h
    @programmes = Programme.pluck(:numero, :id).to_h { |numero, id| [numero.to_s, id] }
    @missions = Mission.pluck(:programme_id, :id).to_h
    @organismes_par_siren = Organisme.where.not(siren: [nil, '']).index_by { |organisme| normaliser_siren(organisme.siren) }
    # Organismes sans siren, retrouvés par leur nom (espaces superflus ignorés : certains noms finissent par un espace)
    @organismes_sans_siren = Organisme.where(siren: [nil, '']).index_by { |organisme| cle_nom(organisme.nom) }
  end

  # --- Organisme -----------------------------------------------------------

  def importer_organisme(ligne)
    siren = ligne['Siren'].to_s.gsub(/\D/, '').presence
    return erreur(ligne, 'nom manquant') if ligne['Nom'].to_s.strip.empty?

    organisme = siren ? @organismes_par_siren[normaliser_siren(siren)] : @organismes_sans_siren[cle_nom(ligne['Nom'])]
    organisme ||= Organisme.new(siren: siren, statut: 'valide')
    nouveau = organisme.new_record?

    # Nom repris tel qu'il est écrit dans le fichier
    organisme.assign_attributes(attributs(ligne, organisme).merge(nom: ligne['Nom'].to_s))
    affecter_reference(organisme, :controleur_id, @users, ligne['Contrôleur Référent OPERA'], ligne, 'contrôleur')
    affecter_reference(organisme, :bureau_id, @users, ligne['Bureau rattachement'], ligne, 'bureau')
    affecter_reference(organisme, :ministere_id, @ministeres, ligne['Ministère tutelle'], ligne, 'ministère de tutelle')

    modifie = organisme.changed?
    return erreur(ligne, organisme.errors.full_messages.to_sentence) if modifie && !organisme.save

    @resultat[nouveau ? :crees : (modifie ? :mis_a_jour : :inchanges)] += 1
    [organisme, ligne]
  end

  # Attribut => [colonne du fichier, type]
  COLONNES = {
    acronyme: ['Acronyme', :texte],
    etat: ['État', :texte],
    date_creation: ['Date création', :date],
    famille: ['Famille', :texte],
    nature: ['Nature juridique', :texte],
    date_previsionnelle_dissolution: ['Date prévisionnelle dissolution', :date],
    date_dissolution: ['Date dissolution', :date],
    effet_dissolution: ['Effet dissolution', :texte],
    texte_institutif: ['Textes institutifs', :texte],
    commentaire: ['Commentaire', :texte],
    gbcp_1: ['GBCP Titre I', :booleen],
    agent_comptable_present: ['Agent comptable', :booleen],
    degre_gbcp: ['Champ application GBCP', :texte],
    gbcp_3: ['GBCP Titre III', :booleen],
    comptabilite_budgetaire: ['Comptabilité budgétaire', :texte],
    presence_controle: ['Présence contrôle', :booleen],
    nature_controle: ['Nature contrôle', :texte],
    texte_soumission_controle: ['Référence texte soumission contrôle', :texte],
    autorite_controle: ['Autorité contrôle', :texte],
    texte_reglementaire_controle: ['Texte réglementaire désignation autorité contrôle', :texte],
    arrete_controle: ['Référence arrêté contrôle', :texte],
    document_controle_present: ['Document contrôle', :booleen],
    arrete_nomination: ['Référence arrêté nomination commissaire gouvernement', :texte],
    tutelle_financiere: ['Tutelle financière MCP', :booleen],
    delegation_approbation: ['Délégation approbation BI/BR/CF', :booleen],
    autorite_approbation: ['Autorité chargée approbation BI/BR/CF', :texte],
    admin_db_present: ['Admin DB', :booleen],
    admin_db_fonction: ['Fonction Admin', :texte],
    admin_preca: ['Présence DB préCA', :booleen],
    controleur_preca: ['Présence Controleur préCA', :booleen],
    controleur_ca: ['Présence Controleur CA', :booleen],
    comite_audit: ['Comité Audit Risques', :booleen],
    apu: ['APU', :booleen],
    arrete_interdiction_odac: ['Arrêté Interdiction emprunt ODAC', :texte]
  }.freeze

  # « N/A » (non applicable, ex. date de dissolution d'un organisme actif) et colonne absente :
  # la valeur existante est conservée.
  # « Non renseigné » : valeur vide (l'export écrit ainsi les valeurs vides, et certaines fiches contiennent
  # le texte « Non renseigné » lui-même : une valeur vide ou égale à « Non renseigné » est laissée telle quelle).
  def attributs(ligne, organisme)
    colonnes = COLONNES.merge(
      ciassp_n: [@colonnes_annees['CIASSP'][0], :booleen], ciassp_n1: [@colonnes_annees['CIASSP'][1], :booleen],
      odal_n: [@colonnes_annees['ODAL'][0], :booleen], odal_n1: [@colonnes_annees['ODAL'][1], :booleen],
      odac_n: [@colonnes_annees['ODAC'][0], :booleen], odac_n1: [@colonnes_annees['ODAC'][1], :booleen]
    )
    colonnes.each_with_object({}) do |(attribut, (colonne, type)), attributs|
      cellule = ligne[colonne].to_s.strip
      next if colonne.nil? || !ligne.key?(colonne) || cellule == 'N/A'
      next if cellule == 'Non renseigné' && [nil, '', 'Non renseigné'].include?(organisme[attribut])

      attributs[attribut] = send(type, ligne[colonne])
    end
  end

  def affecter_reference(organisme, attribut, table, valeur, ligne, libelle)
    nom = nom_reference(valeur)
    if nom.nil?
      organisme[attribut] = nil unless attribut == :controleur_id
    elsif table.key?(nom)
      organisme[attribut] = table[nom]
    else
      avertissement(ligne, "#{libelle} « #{nom} » inconnu en base#{organisme[attribut] ? ', valeur actuelle conservée' : ''}")
    end
  end

  # --- Co-tutelles et rattachements ---------------------------------------

  def importer_co_tutelles(organisme, ligne)
    noms = liste(ligne['Ministères co-tutelle'])
    return if noms.nil?

    ministere_ids = noms.filter_map do |nom|
      @ministeres[nom] || avertissement(ligne, "ministère de co-tutelle « #{nom} » inconnu en base")
    end
    remplacer(organisme.organisme_ministeres, :ministere_id, ministere_ids)
  end

  def importer_rattachements(organisme, ligne)
    valeur = ligne['Organismes rattachement'].to_s.strip
    return if valeur == 'N/A' # organisme actif ou supprimé : rattachements inchangés

    noms = liste(valeur) || []
    destination_ids = noms.filter_map do |nom|
      @organismes_par_nom[cle_nom(nom)] || avertissement(ligne, "organisme de rattachement « #{nom} » introuvable")
    end
    remplacer(organisme.organisme_rattachements, :organisme_destination_id, destination_ids)
  end

  def remplacer(association, cle, ids)
    actuels = association.pluck(cle)
    return if actuels.sort == ids.uniq.sort

    association.where.not(cle => ids).destroy_all
    (ids.uniq - actuels).each { |id| association.create!(cle => id) }
  end

  # --- Opérateur -----------------------------------------------------------

  def importer_operateur(organisme, ligne)
    return if @annees_operateur.empty?

    operateur = organisme.operateur || organisme.build_operateur
    annees_params = @annees_operateur.to_h do |annee|
      saisie = { 'operateur' => booleen(ligne["Opérateur #{annee}"]) == true }
      saisie['budget_vert'] = booleen(ligne["Soumis au budget vert #{annee}"]) == true if @annees_budget_vert.include?(annee)
      [annee.to_s, saisie]
    end
    operateur.appliquer_annees(annees_params, @annees_operateur)

    if operateur.annees?
      programme = texte(ligne['Programme chef file'])&.strip
      if programme && @programmes.key?(programme.to_i.to_s)
        operateur.programme_id = @programmes[programme.to_i.to_s]
        operateur.mission_id = @missions[operateur.programme_id] || operateur.mission_id
      elsif programme
        avertissement(ligne, "programme chef de file « #{programme} » inconnu en base#{operateur.programme_id ? ', valeur actuelle conservée' : ''}")
      end
      operateur.presence_categorie = booleen(ligne['Appartenance catégorie opérateurs'])
      operateur.nom_categorie = texte(ligne['Nom catégorie'])
    end

    if operateur.new_record?
      return unless operateur.annees?
      return avertissement(ligne, 'opérateur non créé : programme chef de file ou mission manquant') unless operateur.programme_id && operateur.mission_id
    end

    return erreur(ligne, "opérateur : #{operateur.errors.full_messages.to_sentence}") unless operateur.save
    return if operateur.supprimer_si_sans_annee!

    programmes = liste(ligne['Autres Programmes financeurs'])
    return if programmes.nil? && ligne['Autres Programmes financeurs'].to_s.strip == 'N/A'

    programme_ids = (programmes || []).filter_map do |numero|
      @programmes[numero.to_i.to_s] || avertissement(ligne, "programme annexe « #{numero} » inconnu en base")
    end
    remplacer(operateur.operateur_programmes, :programme_id, programme_ids)
  end

  # --- Conversions ---------------------------------------------------------

  # Texte repris tel quel (espaces compris) ; « Non renseigné » / « N/A » / vide => nil
  def texte(valeur)
    valeur = valeur.to_i if valeur.is_a?(Float) && valeur == valeur.to_i
    valeur = valeur.to_s
    VIDES_TEXTE.include?(valeur.strip) ? nil : valeur
  end

  # Nom d'une référence (contrôleur, ministère...) : « Aucun » => nil
  def nom_reference(valeur)
    nom = texte(valeur)&.strip
    nom == 'Aucun' ? nil : nom
  end

  def booleen(valeur)
    case valeur.to_s.strip
    when 'Oui' then true
    when 'Non' then false
    end
  end

  def date(valeur)
    return valeur if valeur.is_a?(Date)
    return if texte(valeur).nil?

    Date.strptime(valeur.to_s.strip, '%d/%m/%Y')
  rescue ArgumentError
    nil
  end

  # « ["A", "B"] » ou « [113] » (format de l'export) ; « Aucun » / « Non renseigné » = liste vide ; « N/A » = non concerné
  def liste(valeur)
    valeur = valeur.to_s.strip
    return nil if valeur == 'N/A'
    return [] if VIDES_LISTE.include?(valeur)

    Array(JSON.parse(valeur)).map { |element| element.to_s.strip }
  rescue JSON::ParserError
    valeur.split(',').map(&:strip)
  end

  def cle_nom(nom)
    nom.to_s.unicode_normalize(:nfc).squish.downcase
  end

  def normaliser_siren(siren)
    OperateurAnnee.normaliser_siren(siren)
  end

  def erreur(ligne, message)
    @resultat[:erreurs] << "Ligne #{ligne['_ligne']} (#{ligne['Nom']}) : #{message}"
    nil
  end

  def avertissement(ligne, message)
    @resultat[:avertissements] << "Ligne #{ligne['_ligne']} (#{ligne['Nom']}) : #{message}"
    nil
  end
end
