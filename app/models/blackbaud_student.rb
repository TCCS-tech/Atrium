class BlackbaudStudent < ApplicationRecord
  has_many :blackbaud_student_relations, foreign_key: :student_bb_id, primary_key: :bb_id, dependent: :delete_all
  has_many :blackbaud_relations, through: :blackbaud_student_relations

  validates :bb_id, presence: true, uniqueness: true
  validates :firstname, presence: true
  validates :lastname, presence: true
  validates :grad_year, presence: true, numericality: { only_integer: true }

  scope :active, -> { where(archived: nil) }
  scope :archived, -> { where.not(archived: nil) }

  def full_name
    "#{firstname} #{lastname}".strip
  end

  def archived?
    archived.present?
  end
end
