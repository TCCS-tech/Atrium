class OnerosterUser < ApplicationRecord
  validates :source_id, presence: true, uniqueness: true

  scope :active, -> { where(archived: nil) }
  scope :archived, -> { where.not(archived: nil) }
  scope :parents, -> { active.where(role: %w[parent guardian relative]) }
  scope :students, -> { active.where(role: "student") }
  scope :teachers, -> { active.where(role: "teacher") }

  def self.find_active_parent(firstname:, lastname:)
    return none if firstname.blank? || lastname.blank?

    parents.where(
      "LOWER(firstname) = ? AND LOWER(lastname) = ?",
      firstname.to_s.squish.downcase,
      lastname.to_s.squish.downcase
    )
  end

  def self.children_firstnames_for_parent(firstname:, lastname:)
    matched_parents = find_active_parent(firstname:, lastname:).to_a
    return [] if matched_parents.empty?

    parent_source_ids = matched_parents.map(&:source_id)
    parent_agent_ids = matched_parents.flat_map(&:agents).compact_blank.uniq

    student_scope = students.where("agents && ARRAY[?]::varchar[]", parent_source_ids)
    if parent_agent_ids.any?
      student_scope = student_scope.or(students.where(source_id: parent_agent_ids))
    end

    student_scope.pluck(:firstname).compact_blank.uniq.sort
  end

  def full_name
    "#{firstname} #{lastname}".strip
  end

  def archived?
    archived.present?
  end

  # Returns active student records where this user's source_id is listed in agents
  def linked_students
    OnerosterUser.students.where("agents @> ARRAY[?]::varchar[]", source_id)
  end
end
