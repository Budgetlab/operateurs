ActiveAdmin.register OperateurAnnee do
  menu label: 'Années opérateur'
  includes operateur: :organisme

  permit_params :operateur_id, :annee, :budget_vert

  # Règle : un opérateur sur aucune année n'a pas de fiche opérateur.
  # Après suppression d'une année (unitaire ou par lot) ou changement d'opérateur, la fiche devenue vide est supprimée.
  controller do
    def destroy_resource(ligne)
      operateur = ligne.operateur
      super
      operateur.supprimer_si_sans_annee!
    end

    def update_resource(ligne, attributes)
      ancien_operateur = ligne.operateur
      resultat = super
      ancien_operateur.supprimer_si_sans_annee! if ligne.operateur_id != ancien_operateur.id
      resultat
    end
  end

  filter :annee
  filter :budget_vert

  index do
    selectable_column
    id_column
    column('Organisme') { |ligne| ligne.operateur.organisme.nom }
    column :annee
    column :budget_vert
    column :updated_at
    actions
  end

  form do |f|
    f.semantic_errors
    f.inputs do
      f.input :operateur, collection: Operateur.includes(:organisme).map { |op| [op.organisme.nom, op.id] }.sort
      f.input :annee
      f.input :budget_vert, hint: "Uniquement à partir de #{OperateurAnnee::PREMIERE_ANNEE_BUDGET_VERT}"
    end
    f.actions
  end
end
