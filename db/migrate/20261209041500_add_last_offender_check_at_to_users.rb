class AddLastOffenderCheckAtToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :last_offender_check_at, :datetime
  end
end
