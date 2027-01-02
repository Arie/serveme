# typed: true
# frozen_string_literal: true

class CreateTranslationEdits < ActiveRecord::Migration[8.1]
  def change
    create_table :translation_edits do |t|
      t.references :user, null: false, foreign_key: true
      t.string :locale, null: false
      t.string :key, null: false
      t.text :original, null: false
      t.text :value, null: false
      t.timestamps
      t.index [ :locale, :key ]
    end
  end
end
