class BlackbaudStudent < ApplicationRecord
  validates :bb_id, presence: true, uniqueness: true
  validates :firstname, presence: true
  validates :lastname, presence: true

  scope :active, -> { where(archived: nil) }
  scope :archived, -> { where.not(archived: nil) }

  def full_name
    "#{firstname} #{lastname}".strip
  end

  def archived?
    archived.present?
  end
end
