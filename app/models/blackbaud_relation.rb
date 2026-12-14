class BlackbaudRelation < ApplicationRecord
  has_many :blackbaud_student_relations, foreign_key: :relation_bb_id, primary_key: :bb_id, dependent: :delete_all
  has_many :blackbaud_students, through: :blackbaud_student_relations

  validates :bb_id, presence: true, uniqueness: true
  validates :firstname, presence: true
  validates :lastname, presence: true

  def self.find_by_name(firstname:, lastname:)
    return none if firstname.blank? || lastname.blank?

    where(
      "LOWER(firstname) = ? AND LOWER(lastname) = ?",
      firstname.to_s.squish.downcase,
      lastname.to_s.squish.downcase
    )
  end

  def self.student_relations_for(firstname:, lastname:)
    return [] if firstname.blank? || lastname.blank?

    BlackbaudStudentRelation
      .joins(:blackbaud_relation)
      .eager_load(:blackbaud_student)
      .where(
        "LOWER(blackbaud_relations.firstname) = ? AND LOWER(blackbaud_relations.lastname) = ?",
        firstname.to_s.squish.downcase,
        lastname.to_s.squish.downcase
      )
      .order(Arel.sql("blackbaud_students.archived IS NOT NULL ASC, blackbaud_students.lastname ASC, blackbaud_students.firstname ASC, blackbaud_student_relations.relationship ASC"))
      .to_a
      .uniq { |link| [ link.student_bb_id, link.relationship ] }
  end

  def self.active_students_for(firstname:, lastname:)
    relation_ids = find_by_name(firstname:, lastname:).pluck(:bb_id)
    return [] if relation_ids.empty?

    BlackbaudStudentRelation
      .joins(:blackbaud_student)
      .merge(BlackbaudStudent.active)
      .where(relation_bb_id: relation_ids)
      .order("blackbaud_students.firstname ASC, blackbaud_students.lastname ASC, blackbaud_student_relations.relationship ASC")
      .pluck("blackbaud_students.firstname", "blackbaud_students.lastname", "blackbaud_student_relations.relationship")
      .map do |student_first, student_last, relationship|
        {
          "name" => "#{student_first} #{student_last}".strip,
          "relationship" => relationship
        }
      end
      .uniq
  end

  def full_name
    "#{firstname} #{lastname}".strip
  end
end
