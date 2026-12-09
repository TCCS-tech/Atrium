class AddOnerosterChildrenToVisits < ActiveRecord::Migration[8.1]
  def change
    add_column :visits, :oneroster_children, :string, array: true
  end
end
