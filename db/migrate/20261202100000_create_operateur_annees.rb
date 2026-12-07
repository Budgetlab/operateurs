# frozen_string_literal: true

# Remplace les colonnes relatives operateur_nf / operateur_n / operateur_n1 / operateur_n2
# par une ligne par année (absolue) dans operateur_annees.
# Une ligne existe uniquement si l'organisme est opérateur cette année-là.
class CreateOperateurAnnees < ActiveRecord::Migration[8.1]
  # Correspondance figée au moment de la migration (décembre 2026) :
  # les données sont considérées à jour avec N = 2026.
  CORRESPONDANCE = {
    'operateur_nf' => 2027,
    'operateur_n' => 2026,
    'operateur_n1' => 2025,
    'operateur_n2' => 2024
  }.freeze

  def up
    create_table :operateur_annees do |t|
      t.references :operateur, null: false, foreign_key: true, index: false
      t.integer :annee, null: false
      t.boolean :budget_vert, null: false, default: false
      t.timestamps
    end
    add_index :operateur_annees, %i[operateur_id annee], unique: true
    add_index :operateur_annees, :annee

    CORRESPONDANCE.each do |colonne, annee|
      execute <<~SQL.squish
        INSERT INTO operateur_annees (operateur_id, annee, budget_vert, created_at, updated_at)
        SELECT id, #{annee}, false, NOW(), NOW()
        FROM operateurs
        WHERE #{colonne} = true
      SQL
    end

    remove_column :operateurs, :operateur_nf
    remove_column :operateurs, :operateur_n
    remove_column :operateurs, :operateur_n1
    remove_column :operateurs, :operateur_n2
  end

  def down
    CORRESPONDANCE.each_key { |colonne| add_column :operateurs, colonne, :boolean }

    CORRESPONDANCE.each do |colonne, annee|
      execute <<~SQL.squish
        UPDATE operateurs
        SET #{colonne} = EXISTS (
          SELECT 1 FROM operateur_annees
          WHERE operateur_annees.operateur_id = operateurs.id AND operateur_annees.annee = #{annee}
        )
      SQL
    end

    drop_table :operateur_annees
  end
end
