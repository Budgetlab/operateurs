# frozen_string_literal: true

# Model Operateur
class Operateur < ApplicationRecord
  belongs_to :organisme
  belongs_to :mission
  belongs_to :programme
  has_many :operateur_programmes, dependent: :destroy
  has_many :operateur_annees, -> { order(annee: :desc) }, dependent: :destroy, autosave: true, inverse_of: :operateur

  # Date à partir de laquelle l'année N+1 est affichée sur la fiche organisme.
  def self.bascule_n_plus_1?(date = Date.today)
    date >= Date.new(date.year, 9, 30)
  end

  # Années modifiables dans le formulaire : N+1, N, N-1, N-2.
  def self.annees_saisissables(date = Date.today)
    [date.year + 1, date.year, date.year - 1, date.year - 2]
  end

  # Années affichées sur la fiche : N+1 seulement à partir du 30/09.
  def self.annees_affichees(date = Date.today)
    bascule_n_plus_1?(date) ? annees_saisissables(date) : annees_saisissables(date).drop(1)
  end

  def annee(valeur)
    operateur_annees.detect { |ligne| ligne.annee == valeur.to_i && !ligne.marked_for_destruction? }
  end

  def operateur_en?(valeur)
    annee(valeur).present?
  end

  def budget_vert_en?(valeur)
    annee(valeur)&.budget_vert || false
  end

  def annees?
    operateur_annees.any? { |ligne| !ligne.marked_for_destruction? }
  end

  # Règle : un organisme opérateur sur aucune année n'a pas de fiche opérateur.
  # Supprime la fiche (et ses programmes annexes) si plus aucune année n'est enregistrée en base.
  # Renvoie true si la fiche a été supprimée.
  def supprimer_si_sans_annee!
    return false if destroyed? || OperateurAnnee.exists?(operateur_id: id)

    destroy!
    true
  end

  # annees_params : { "2027" => { "operateur" => "true", "budget_vert" => "false" }, ... }
  # Seules les années listées dans annees_modifiables sont touchées, l'historique est conservé.
  # Rien n'est enregistré : les changements partent au prochain save.
  def appliquer_annees(annees_params, annees_modifiables = self.class.annees_saisissables)
    annees_params = (annees_params || {}).to_h.stringify_keys
    annees_modifiables.each do |valeur|
      saisie = (annees_params[valeur.to_s] || {}).to_h.stringify_keys
      ligne = annee(valeur)
      if ActiveModel::Type::Boolean.new.cast(saisie['operateur'])
        ligne ||= operateur_annees.build(annee: valeur)
        # Sans valeur « budget_vert » (ex. fichier sans colonne budget vert), la valeur existante est conservée
        ligne.budget_vert = ActiveModel::Type::Boolean.new.cast(saisie['budget_vert']) || false if saisie.key?('budget_vert')
      elsif ligne
        ligne.mark_for_destruction
      end
    end
  end

  def self.ransackable_attributes(auth_object = nil)
    ["created_at", "id", "id_value", "mission_id", "nom_categorie", "organisme_id", "presence_categorie", "programme_id", "updated_at"]
  end
  def self.ransackable_associations(auth_object = nil)
    ["mission", "operateur_annees", "operateur_programmes", "organisme", "programme"]
  end
end
