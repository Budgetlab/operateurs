ActiveAdmin.register Operateur do
  # Pas de création ici : une fiche opérateur sans année est interdite.
  # Les opérateurs se créent depuis la fiche organisme (bloc Opérateur), qui exige au moins une année.
  actions :all, except: :new

  # See permitted parameters documentation:
  # https://github.com/activeadmin/activeadmin/blob/master/docs/2-resource-customization.md#setting-up-strong-parameters
  #
  # Uncomment all parameters which should be permitted for assignment
  #
  permit_params :organisme_id, :presence_categorie, :nom_categorie, :mission_id, :programme_id
  #
  # or
  #
  # permit_params do
  #   permitted = [:organisme_id, :presence_categorie, :nom_categorie, :mission_id, :programme_id]
  #   permitted << :other if params[:action] == 'create' && current_user.admin?
  #   permitted
  # end

  show do
    default_main_content
    panel 'Années opérateur' do
      table_for resource.operateur_annees do
        column :annee
        column('Soumis au budget vert') { |ligne| ligne.budget_vert ? 'Oui' : 'Non' }
        column('') { |ligne| link_to 'Modifier', edit_admin_operateur_annee_path(ligne) }
      end
    end
  end
end
