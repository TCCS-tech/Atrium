class AddAutoCheckoutAtToVisits < ActiveRecord::Migration[8.1]
  def change
    add_column :visits, :auto_checkout_at, :datetime
  end
end
