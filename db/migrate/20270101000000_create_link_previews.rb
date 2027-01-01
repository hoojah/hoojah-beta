class CreateLinkPreviews < ActiveRecord::Migration[8.1]
  def change
    create_table :link_previews do |t|
      t.string :url, null: false
      t.integer :status, null: false, default: 0
      t.string :host
      t.string :title
      t.string :description
      t.datetime :fetched_at

      t.timestamps
    end

    add_index :link_previews, :url, unique: true
  end
end
