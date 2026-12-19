class AddSessionTokenToUsers < ActiveRecord::Migration[8.1]
  # Nullable, no default: a metadata-only add on Postgres, safe under strong_migrations
  # on the populated users table, and NO backfill on purpose. User#authenticatable_salt
  # only mixes the token in once it is set, so existing sessions and remember cookies
  # keep validating across the deploy; the column is first written when a user signs
  # out of all their devices.
  def change
    add_column :users, :session_token, :string
  end
end
