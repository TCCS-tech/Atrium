# Seed default staff/kiosk accounts and sample visitor data for development

admin = User.find_or_create_by!(email: "admin@tccs.org") do |u|
  u.firstname = "Front Desk"
  u.lastname = "Admin"
  u.user_type = "employee"
  u.role = "admin"
  u.phone = "7605550100"
  u.company = "Tri-City Christian School"
end

User.find_or_create_by!(email: "kiosk@tccs.org") do |u|
  u.firstname = "Lobby"
  u.lastname = "Kiosk"
  u.user_type = "employee"
  u.role = "user"
  u.company = "Tri-City Christian School"
end

if Rails.env.development?
  guardian = User.find_or_create_by!(email: "sarah.miller@example.com") do |u|
    u.firstname = "Sarah"
    u.lastname = "Miller"
    u.user_type = "guardian"
    u.role = "visitor"
    u.phone = "7605550142"
    u.date_of_birth = Date.new(1984, 5, 14)
    u.assign_license!(license_number: "D1234567", state: "CA")
  end

  vendor = User.find_or_create_by!(email: "carlos.reyes@pacificplumbing.example") do |u|
    u.firstname = "Carlos"
    u.lastname = "Reyes"
    u.user_type = "vendor"
    u.role = "visitor"
    u.phone = "7605550199"
    u.company = "Pacific Coast Plumbing"
    u.date_of_birth = Date.new(1979, 11, 2)
    u.assign_license!(license_number: "F9876543", state: "CA")
  end

  BlacklistEntry.find_or_create_by!(firstname: "Marcus", lastname: "Vance") do |b|
    b.date_of_birth = Date.new(1980, 3, 21)
    b.notes = "Do not admit without Principal approval."
    b.created_by = admin
  end

  unless guardian.on_campus?
    Visit.create!(visitor: guardian, status: "checked_in", checked_in_at: Time.zone.now - 45.minutes)
  end

  unless vendor.visits.exists?
    Visit.create!(
      visitor: vendor,
      status: "checked_out",
      checked_in_at: Time.zone.now - 3.hours,
      checked_out_at: Time.zone.now - 1.hour,
      checkout_method: "self"
    )
  end
end

puts "Seeded Atrium (Admin: admin@tccs.org, Kiosk: kiosk@tccs.org)"
