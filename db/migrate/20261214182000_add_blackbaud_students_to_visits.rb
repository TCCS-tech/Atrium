class AddBlackbaudStudentsToVisits < ActiveRecord::Migration[8.1]
  def change
    add_column :visits, :blackbaud_students, :jsonb
  end
end
