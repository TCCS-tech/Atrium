class SecurityContact < ApplicationRecord
  belongs_to :created_by, class_name: "User", optional: true

  normalizes :name, with: ->(v) { v.to_s.squish }
  normalizes :phone, with: ->(v) { User.normalize_phone(v) }

  validates :name, :phone, presence: true

  scope :active, -> { where(active: true) }
  scope :alphabetical, -> { order(:name) }
end
