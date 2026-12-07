# frozen_string_literal: true

# Règle : un organisme opérateur sur aucune année n'a pas de fiche opérateur.
# Supprime les fiches opérateur restées sans aucune ligne operateur_annees
# (organismes dont les 4 anciennes colonnes étaient toutes à Non avant CreateOperateurAnnees).
class SupprimerOperateursSansAnnee < ActiveRecord::Migration[8.1]
  SANS_ANNEE = <<~SQL.squish
    SELECT operateurs.id FROM operateurs
    WHERE NOT EXISTS (SELECT 1 FROM operateur_annees WHERE operateur_annees.operateur_id = operateurs.id)
  SQL

  def up
    say_with_time 'Suppression des fiches opérateur sans année' do
      execute "DELETE FROM operateur_programmes WHERE operateur_id IN (#{SANS_ANNEE})"
      execute("DELETE FROM operateurs WHERE id IN (#{SANS_ANNEE})").cmd_tuples
    end
  end

  def down
    # Données supprimées : rien à restaurer.
  end
end
