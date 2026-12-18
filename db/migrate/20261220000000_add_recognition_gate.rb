class AddRecognitionGate < ActiveRecord::Migration[8.2]
  def change
    add_column :discussions, :case_stage, :string, default: "deep_listening", null: false, if_not_exists: true

    create_table :recognition_statements do |t|
      t.integer :discussion_id, null: false
      t.integer :user_id, null: false
      t.string :kind, null: false
      t.integer :target_id
      t.text :body, null: false
      t.datetime :confirmed_at
      t.integer :confirmed_by_id

      t.timestamps
    end

    add_index :recognition_statements, %i[discussion_id kind]
    add_index :recognition_statements, :user_id
    add_index :recognition_statements, :target_id
    add_index :recognition_statements, :confirmed_by_id
    add_foreign_key :recognition_statements, :discussions, on_delete: :cascade
    add_foreign_key :recognition_statements, :users, column: :user_id, on_delete: :cascade
    add_foreign_key :recognition_statements, :users, column: :confirmed_by_id, on_delete: :nullify

    add_check_constraint :discussions,
      "case_stage IN ('deep_listening', 'discernment_proposals', 'legal_crystallization')",
      name: "discussions_case_stage"
    add_check_constraint :recognition_statements,
      "kind IN ('narrative', 'reflection')",
      name: "recognition_statements_kind"
    add_check_constraint :recognition_statements,
      "(kind = 'narrative' AND target_id IS NULL) OR (kind = 'reflection' AND target_id IS NOT NULL)",
      name: "recognition_statements_target"
    add_check_constraint :recognition_statements,
      "kind = 'reflection' OR (confirmed_at IS NULL AND confirmed_by_id IS NULL)",
      name: "recognition_statements_confirmation_kind"
    add_check_constraint :recognition_statements,
      "(confirmed_at IS NULL AND confirmed_by_id IS NULL) OR (confirmed_at IS NOT NULL AND confirmed_by_id IS NOT NULL)",
      name: "recognition_statements_confirmation_complete"
  end
end
