class SmsBroadcast < ApplicationRecord
  belongs_to :sender, class_name: "User"

  validates :message, presence: true, length: { maximum: 1600 }
  validates :sent_at, presence: true

  scope :recent, -> { order(sent_at: :desc) }

  def self.deliver_to_on_campus!(sender:, message:)
    recipients = User.on_campus.with_phone.to_a
    result = SmsGateway.deliver_bulk(recipients: recipients, message: message)

    create!(
      sender: sender,
      message: message,
      recipient_count: result[:sent_count],
      status: result[:status],
      sent_at: Time.zone.now
    )
  end
end
