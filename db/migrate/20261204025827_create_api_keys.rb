class CreateApiKeys < ActiveRecord::Migration[8.1]
  def change
    create_table :api_keys do |t|
      t.string :name, null: false
      t.string :value_digest, null: false

      t.timestamps
    end
    add_index :api_keys, :value_digest, unique: true
  end
end
