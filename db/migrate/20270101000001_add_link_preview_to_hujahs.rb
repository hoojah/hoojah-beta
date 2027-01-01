class AddLinkPreviewToHujahs < ActiveRecord::Migration[8.1]
  # hujahs is populated: index built concurrently, foreign key added unvalidated and then
  # validated, so neither step holds a long lock. Both need to run outside a transaction.
  disable_ddl_transaction!

  def change
    add_reference :hujahs, :link_preview, null: true, index: {algorithm: :concurrently}
    add_foreign_key :hujahs, :link_previews, validate: false
    validate_foreign_key :hujahs, :link_previews
  end
end
