class AddSexOffenderRawResponseToVisits < ActiveRecord::Migration[8.1]
  def change
    add_column :visits, :sex_offender_raw_response, :jsonb, null: false, default: {}
  end
end
