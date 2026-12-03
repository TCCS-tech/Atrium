class AddLocationToVisits < ActiveRecord::Migration[8.1]
  def change
    add_column :visits, :location, :string
    add_index :visits, :location
  end
end
