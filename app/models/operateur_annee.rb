# frozen_string_literal: true

# Année pendant laquelle un organisme est opérateur.
# Une ligne n'existe que si l'organisme est opérateur cette année-là.
class OperateurAnnee < ApplicationRecord
  PREMIERE_ANNEE_BUDGET_VERT = 2026

  belongs_to :operateur

  validates :annee, presence: true, uniqueness: { scope: :operateur_id }

  # Le budget vert n'existe qu'à partir de 2026 : on le force à false avant.
  before_validation { self.budget_vert = false unless self.class.budget_vert_applicable?(annee) }

  def self.budget_vert_applicable?(annee)
    annee.present? && annee.to_i >= PREMIERE_ANNEE_BUDGET_VERT
  end

  # Import de la liste des opérateurs soumis au budget vert.
  # Fichier xlsx, 1re ligne = en-têtes, une colonne « Siren » obligatoire,
  # une colonne « Année » facultative (sinon l'année choisie dans le formulaire est utilisée).
  # Pour chaque organisme du fichier : budget vert => Oui pour l'année. S'il n'était pas opérateur
  # cette année-là, l'année opérateur est ajoutée. Les organismes absents du fichier ne sont pas modifiés.
  # Un organisme sans fiche opérateur (programme chef de file inconnu) ne peut pas être ajouté : il est signalé.
  def self.import_budget_vert(file, annee_par_defaut)
    sheet = Roo::Spreadsheet.open(file.path, extension: :xlsx)
    entetes = sheet.row(1).map { |entete| I18n.transliterate(entete.to_s).strip.downcase }
    col_siren = entetes.index { |entete| entete.include?('siren') }
    col_annee = entetes.index { |entete| %w[annee exercice].include?(entete) }
    raise ArgumentError, 'Colonne « Siren » introuvable sur la première ligne du fichier.' unless col_siren

    sirens_par_annee = Hash.new { |hash, annee| hash[annee] = Set.new }
    (2..(sheet.last_row || 1)).each do |numero|
      ligne = sheet.row(numero)
      siren = normaliser_siren(ligne[col_siren])
      next if siren.blank?

      annee = col_annee && ligne[col_annee].present? ? ligne[col_annee].to_i : annee_par_defaut.to_i
      sirens_par_annee[annee] << siren
    end
    raise ArgumentError, 'Aucun siren trouvé dans le fichier.' if sirens_par_annee.empty?

    annees_invalides = sirens_par_annee.keys.reject { |annee| budget_vert_applicable?(annee) }
    if annees_invalides.any?
      raise ArgumentError, "Le budget vert n'existe qu'à partir de #{PREMIERE_ANNEE_BUDGET_VERT} " \
                           "(année(s) du fichier : #{annees_invalides.sort.join(', ')})."
    end

    organismes_par_siren = Organisme.where.not(siren: [nil, '']).pluck(:siren, :id, :nom)
                                    .to_h { |siren, id, nom| [normaliser_siren(siren), [id, nom]] }
    operateurs_par_organisme = Operateur.includes(:operateur_annees).index_by(&:organisme_id)

    transaction do
      sirens_par_annee.map do |annee, sirens|
        resultat = { annee: annee, deja_oui: 0, oui: 0, ajoutes: [], sans_fiche_operateur: [], sirens_inconnus: [] }
        sirens.sort.each do |siren|
          organisme_id, nom = organismes_par_siren[siren]
          next resultat[:sirens_inconnus] << siren unless organisme_id

          operateur = operateurs_par_organisme[organisme_id]
          next resultat[:sans_fiche_operateur] << "#{nom} (#{siren})" unless operateur

          ligne = operateur.annee(annee)
          if ligne.nil?
            operateur.operateur_annees.create!(annee: annee, budget_vert: true)
            resultat[:ajoutes] << "#{nom} (#{siren})"
          elsif ligne.budget_vert
            resultat[:deja_oui] += 1
          else
            ligne.update!(budget_vert: true)
            resultat[:oui] += 1
          end
        end
        resultat
      end
    end
  end

  # Recopie les opérateurs de l'année source sur l'année cible (budget vert à Non : il se renseigne par année).
  # Refusé si l'année cible a déjà des opérateurs. Renvoie le nombre d'opérateurs créés.
  def self.dupliquer_annee(source, cible)
    raise ArgumentError, "Il y a déjà des opérateurs en #{cible}." if where(annee: cible).exists?

    operateur_ids = where(annee: source).pluck(:operateur_id)
    raise ArgumentError, "Aucun opérateur en #{source} à dupliquer." if operateur_ids.empty?

    maintenant = Time.current
    insert_all!(operateur_ids.map do |operateur_id|
      { operateur_id: operateur_id, annee: cible, budget_vert: false, created_at: maintenant, updated_at: maintenant }
    end)
    operateur_ids.size
  end

  # Chiffres uniquement, sans les zéros de tête (certains sirens ont perdu leurs zéros en base)
  def self.normaliser_siren(valeur)
    valeur = valeur.to_i if valeur.is_a?(Float)
    valeur.to_s.gsub(/\D/, '').sub(/\A0+/, '').presence
  end

  def self.ransackable_attributes(auth_object = nil)
    %w[annee budget_vert created_at id operateur_id updated_at]
  end

  def self.ransackable_associations(auth_object = nil)
    %w[operateur]
  end
end
