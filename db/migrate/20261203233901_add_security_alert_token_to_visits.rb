class AddSecurityAlertTokenToVisits < ActiveRecord::Migration[8.1]
  def change
    add_column :visits, :security_alert_token, :string
    add_index :visits, :security_alert_token, unique: true, where: "security_alert_token IS NOT NULL"
  end
end
