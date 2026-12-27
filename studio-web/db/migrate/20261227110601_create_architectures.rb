class CreateArchitectures < ActiveRecord::Migration[7.1]
  def change
    create_table :architectures do |t|
      t.string :name
      t.text :description
      t.jsonb :canvas_data
      t.text :cfn_yaml
      t.boolean :guardrail_passed
      t.jsonb :guardrail_warnings

      t.timestamps
    end
  end
end
