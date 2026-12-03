class BlacklistEntry < ApplicationRecord
  belongs_to :created_by, class_name: "User", optional: true

  normalizes :firstname, :lastname, with: ->(v) { v.to_s.squish }
  normalizes :phone, with: ->(v) { User.normalize_phone(v) }

  validates :firstname, :lastname, presence: true

  scope :alphabetical, -> { order(:lastname, :firstname) }

  def self.matching_visitor(firstname:, lastname:, date_of_birth: nil, phone: nil)
    return none if firstname.blank? || lastname.blank?

    candidates = where(
      "LOWER(firstname) = ? AND LOWER(lastname) = ?",
      firstname.to_s.squish.downcase,
      lastname.to_s.squish.downcase
    )

    normalized_phone = User.normalize_phone(phone)

    candidates.select do |entry|
      dob_ok = entry.date_of_birth.blank? || date_of_birth.blank? || entry.date_of_birth == date_of_birth.to_date
      phone_ok = entry.phone.blank? || normalized_phone.blank? || entry.phone == normalized_phone
      dob_ok && phone_ok
    end
  end

  def full_name
    "#{firstname} #{lastname}".strip
  end
end
