# frozen_string_literal: true

# Controller Pages operateurs
class OperateursController < ApplicationController
  before_action :authenticate_admin!
  def index
    annees = OperateurAnnee.distinct.order(annee: :desc).pluck(:annee)
    @annee_selectionnee = [params[:annee].to_i, Date.today.year].find { |annee| annees.include?(annee) } || annees.first
    @nb_budget_vert = OperateurAnnee.where(budget_vert: true).group(:annee).count
    # Bouton de duplication N -> N+1 proposé tant qu'aucun opérateur n'existe en N+1
    @duplication_possible = annees.include?(Date.today.year) && annees.exclude?(Date.today.year + 1)
    # Une pagination par onglet : paramètre de page propre à l'année (p2027, p2026...),
    # et « annee » ajouté aux liens pour rouvrir le bon onglet après le changement de page.
    @operateurs_par_annee = annees.to_h do |annee|
      lignes = OperateurAnnee.where(annee: annee)
                             .joins(operateur: :organisme)
                             .includes(operateur: %i[organisme mission programme])
                             .order('organismes.nom')
      [annee, pagy(lignes, limit: 20, page_key: "p#{annee}", querify: ->(query) { query['annee'] = annee.to_s })]
    end
  end

  def new
    @organisme = Organisme.find(params[:organisme_id])
    @operateur = Operateur.new
    @programmes = Programme.all.order(numero: :asc)
    @liste_operateur = @operateur.operateur_programmes.pluck(:programme_id)
  end
  def create
    @organisme = Organisme.find(params[:operateur][:organisme_id])
    programmes_to_link = params[:operateur].delete(:programmes)
    @operateur = Operateur.new(operateur_params)
    @operateur.appliquer_annees(annees_params)
    @operateur.save if @operateur.annees?
    update_operateur_programmes(programmes_to_link) if @operateur.persisted?
    redirect_to organisme_path(@organisme)
  end

  def edit
    @organisme = Organisme.find(params[:organisme_id])
    @operateur = Operateur.find(params[:id])
    @programmes = Programme.all.order(numero: :asc)
    @liste_operateur = @operateur.operateur_programmes.pluck(:programme_id)
  end

  def update
    @organisme = Organisme.find(params[:operateur][:organisme_id])
    @operateur = Operateur.find(params[:id])
    programmes_to_link = params[:operateur].delete(:programmes)
    @operateur.assign_attributes(operateur_params)
    @operateur.appliquer_annees(annees_params)
    if @operateur.annees?
      @operateur.save
      update_operateur_programmes(programmes_to_link)
    else
      @operateur.destroy
    end
    redirect_to organisme_path(@organisme)
  end

  # Recopie les opérateurs de l'année en cours sur l'année suivante (ex. en janvier 2027 : 2027 -> 2028)
  def dupliquer
    source = Date.today.year
    nombre = OperateurAnnee.dupliquer_annee(source, source + 1)
    redirect_to operateurs_path(annee: source + 1), status: :see_other,
                notice: "#{nombre} opérateur(s) #{source} dupliqué(s) en #{source + 1} (budget vert à Non)."
  rescue ArgumentError => e
    redirect_to operateurs_path, alert: "Duplication impossible : #{e.message}", status: :see_other
  end

  def import_budget_vert
    annee = params[:annee].to_i
    return redirect_to(operateurs_path(annee: annee), alert: 'Aucun fichier sélectionné.', status: :see_other) if params[:file].blank?

    resultats = OperateurAnnee.import_budget_vert(params[:file], annee)
    redirect_to operateurs_path(annee: resultats.first[:annee]), notice: message_import_budget_vert(resultats), status: :see_other
  rescue ArgumentError, Zip::Error, Roo::Error => e
    redirect_to operateurs_path(annee: annee), alert: "Import impossible : #{e.message}", status: :see_other
  end

  private

  def message_import_budget_vert(resultats)
    resultats.flat_map do |r|
      lignes = ["Budget vert #{r[:annee]} : #{r[:oui]} opérateur(s) passé(s) à Oui, #{r[:deja_oui]} déjà à Oui."]
      if r[:ajoutes].any?
        lignes << "Ajoutés comme opérateurs #{r[:annee]} avec budget vert Oui (#{r[:ajoutes].size}) : #{r[:ajoutes].join(', ')}."
      end
      if r[:sans_fiche_operateur].any?
        lignes << "Non traités, organismes sans fiche opérateur à créer d'abord (#{r[:sans_fiche_operateur].size}) : " \
                  "#{r[:sans_fiche_operateur].join(', ')}."
      end
      lignes << "Siren inconnus (#{r[:sirens_inconnus].size}) : #{r[:sirens_inconnus].join(', ')}." if r[:sirens_inconnus].any?
      lignes
    end.join("\n")
  end

  def operateur_params
    params.require(:operateur).permit(:organisme_id, :presence_categorie, :nom_categorie, :mission_id, :programme_id)
  end

  # { "2027" => { "operateur" => "true", "budget_vert" => "false" }, ... }
  def annees_params
    annees = Operateur.annees_saisissables.to_h { |annee| [annee.to_s, %i[operateur budget_vert]] }
    params.fetch(:annees, {}).permit(annees).to_h
  end

  def update_operateur_programmes(programmes_to_link)
    if programmes_to_link && programmes_to_link.map(&:to_i).reject { |element| element == 0 } != @operateur.operateur_programmes.pluck(:programme_id)
      @operateur.operateur_programmes.destroy_all
      selected_programmes = programmes_to_link || []
      selected_programmes.map(&:to_i).reject { |element| element == 0 }.each do |programme_id|
        @operateur.operateur_programmes.create(programme_id: programme_id)
      end
    end
  end

end
