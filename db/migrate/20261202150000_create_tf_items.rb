# frozen_string_literal: true

class CreateTfItems < ActiveRecord::Migration[8.1]
  def change
    enable_extension "pg_trgm"

    create_table :tf_items do |t|
      t.integer :defindex, null: false, index: { unique: true }
      t.string :name, null: false
      t.string :search_name, null: false
      t.string :kind, null: false
      t.string :classname, null: false
      t.integer :slot
      t.string :item_type
      t.string :classes, array: true, null: false, default: []
      t.index :search_name, using: :gist, opclass: :gist_trgm_ops
    end
  end
end
