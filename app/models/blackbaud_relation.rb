class BlackbaudRelation < ApplicationRecord
  has_many :blackbaud_student_relations, foreign_key: :relation_bb_id, primary_key: :bb_id, dependent: :delete_all
  has_many :blackbaud_students, through: :blackbaud_student_relations

  validates :bb_id, presence: true, uniqueness: true
  validates :firstname, presence: true
  validates :lastname, presence: true

  def full_name
    "#{firstname} #{lastname}".strip
  end
end
