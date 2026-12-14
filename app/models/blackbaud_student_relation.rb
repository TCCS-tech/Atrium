class BlackbaudStudentRelation < ApplicationRecord
  self.primary_key = %i[relation_bb_id student_bb_id]

  belongs_to :blackbaud_student, foreign_key: :student_bb_id, primary_key: :bb_id
  belongs_to :blackbaud_relation, foreign_key: :relation_bb_id, primary_key: :bb_id

  validates :student_bb_id, presence: true
  validates :relation_bb_id, presence: true
  validates :relationship, presence: true
end
