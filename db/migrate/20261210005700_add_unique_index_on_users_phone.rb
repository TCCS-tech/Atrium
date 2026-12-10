class AddUniqueIndexOnUsersPhone < ActiveRecord::Migration[8.1]
  def change
    add_index :users, :phone, unique: true, where: "phone IS NOT NULL AND phone <> ''", name: "index_users_on_unique_phone"
  end
end
