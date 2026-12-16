require "prawn"
require "stringio"

Prawn::Fonts::AFM.hide_m17n_warning = true

class BadgePdfGenerator
  # Brother DK-1234 Die-Cut Name Badge Labels: 60mm x 86mm (printed landscape: 86mm x 60mm)
  MM_TO_PT = 72.0 / 25.4
  PAGE_WIDTH_PT = (86.0 * MM_TO_PT).round(2)   # 243.78 pt
  PAGE_HEIGHT_PT = (60.0 * MM_TO_PT).round(2)  # 170.08 pt

  # Pure black on white avoids thermal dithering and prints razor-sharp on Brother QL-820
  BLACK = "000000"
  WHITE = "FFFFFF"

  def self.render(visit, rotate_for_airprint: false)
    new(
      full_name: visit.visitor.full_name,
      initials: "#{visit.visitor.firstname.to_s.first}#{visit.visitor.lastname.to_s.first}".upcase,
      user_type: visit.visitor.user_type.to_s.upcase,
      company: visit.visitor.company,
      checked_in_at: visit.checked_in_at || visit.created_at || Time.zone.now,
      location: visit.location,
      photo_io: extract_photo_io(visit.visitor),
      rotate_for_airprint: rotate_for_airprint
    ).render
  end

  def self.render_test(location:, rotate_for_airprint: false)
    new(
      full_name: "Test Visitor Badge",
      initials: "OK",
      user_type: "TEST",
      company: "Brother QL-820 / DK-1234",
      checked_in_at: Time.zone.now,
      location: location,
      photo_io: nil,
      rotate_for_airprint: rotate_for_airprint
    ).render
  end

  def self.extract_photo_io(visitor)
    return nil unless visitor&.badge_photo&.attached?

    blob = visitor.badge_photo.blob
    raw = blob.download

    if %w[image/jpeg image/jpg image/png].include?(blob.content_type)
      StringIO.new(raw)
    else
      # Convert WebP/HEIC/etc. to JPEG via libvips so Prawn can embed it reliably
      require "vips"
      image = Vips::Image.new_from_buffer(raw, "")
      StringIO.new(image.write_to_buffer(".jpg", Q: 90))
    end
  rescue StandardError => e
    Rails.logger.warn("[BadgePdfGenerator] Could not embed badge photo: #{e.message}")
    nil
  end

  def initialize(full_name:, initials:, user_type:, company:, checked_in_at:, location:, photo_io:, rotate_for_airprint: false)
    @full_name = pdf_safe(full_name)
    @initials = pdf_safe(initials).presence || "V"
    @user_type = pdf_safe(user_type).presence || "VISITOR"
    @company = pdf_safe(company).presence
    @checked_in_at = checked_in_at || Time.zone.now
    @location = pdf_safe(location).presence
    @photo_io = photo_io
    @rotate_for_airprint = rotate_for_airprint
  end

  def render
    page_size = if @rotate_for_airprint
      [ PAGE_HEIGHT_PT, PAGE_WIDTH_PT ] # 60mm x 86mm portrait for iOS AirPrint 1:1 match
    else
      [ PAGE_WIDTH_PT, PAGE_HEIGHT_PT ] # 86mm x 60mm landscape
    end

    doc = Prawn::Document.new(
      page_size: page_size,
      margin: 0
    )

    if @rotate_for_airprint
      doc.translate(PAGE_HEIGHT_PT, 0) do
        doc.rotate(90, origin: [ 0, 0 ]) do
          draw_badge(doc)
        end
      end
    else
      draw_badge(doc)
    end

    doc.render
  end

  private

  def draw_badge(doc)
    draw_header(doc)
    draw_body(doc)
    draw_footer(doc)
  end

  def draw_header(doc)
    doc.fill_color BLACK
    doc.font "Helvetica", style: :bold, size: 15.5
    doc.text_box "TRI-CITY CHRISTIAN",
      at: [ 8.0, PAGE_HEIGHT_PT - 10.0 ],
      width: PAGE_WIDTH_PT - 16.0,
      height: 22.0,
      align: :center,
      overflow: :shrink_to_fit,
      min_font_size: 11

    doc.stroke_color BLACK
    doc.line_width 1.5
    doc.stroke_horizontal_line 10.0, PAGE_WIDTH_PT - 10.0, at: PAGE_HEIGHT_PT - 34.0
  end

  def draw_body(doc)
    body_top = PAGE_HEIGHT_PT - 42.0
    photo_x = 10.0
    photo_w = 68.0
    photo_h = 92.0

    # Photo frame
    if @photo_io
      begin
        doc.image @photo_io, at: [ photo_x, body_top ], fit: [ photo_w, photo_h ]
      rescue StandardError => e
        Rails.logger.warn("[BadgePdfGenerator] Photo render failed: #{e.message}")
        draw_initials_box(doc, photo_x, body_top, photo_w, photo_h)
      end
    else
      draw_initials_box(doc, photo_x, body_top, photo_w, photo_h)
    end

    doc.stroke_color BLACK
    doc.line_width 1.2
    doc.stroke_rectangle [ photo_x, body_top ], photo_w, photo_h

    # Visitor details on right
    info_x = photo_x + photo_w + 10.0
    info_w = PAGE_WIDTH_PT - info_x - 10.0

    doc.fill_color BLACK
    doc.font "Helvetica", style: :bold, size: 15
    doc.text_box @full_name,
      at: [ info_x, body_top ],
      width: info_w,
      height: 36,
      leading: 1.5,
      overflow: :shrink_to_fit,
      min_font_size: 9

    cursor_y = body_top - 38.0

    subtitle = @company.present? ? "#{@user_type} | #{@company}" : @user_type
    doc.font "Helvetica", style: :bold, size: 8.5
    doc.text_box subtitle,
      at: [ info_x, cursor_y ],
      width: info_w,
      height: 13,
      overflow: :truncate
    cursor_y -= 16.0

    doc.stroke_color BLACK
    doc.line_width 0.75
    doc.stroke_horizontal_line info_x, PAGE_WIDTH_PT - 10.0, at: cursor_y
    cursor_y -= 7.0

    doc.font "Helvetica", style: :bold, size: 9.5
    doc.text_box @checked_in_at.strftime("%a, %b %-d, %Y"),
      at: [ info_x, cursor_y ],
      width: info_w,
      height: 13
    cursor_y -= 14.0

    time_line = "In: #{@checked_in_at.strftime('%-I:%M %p %Z')}"
    time_line = "#{time_line} | #{@location.titleize}" if @location.present?

    doc.font "Helvetica", style: :normal, size: 8.5
    doc.text_box time_line,
      at: [ info_x, cursor_y ],
      width: info_w,
      height: 18,
      overflow: :shrink_to_fit,
      min_font_size: 7
  end

  def draw_initials_box(doc, x, top, width, height)
    doc.fill_color WHITE
    doc.fill_rectangle [ x, top ], width, height
    doc.fill_color BLACK
    doc.font "Helvetica", style: :bold, size: 22
    doc.text_box @initials,
      at: [ x, top - (height / 2.0) + 12 ],
      width: width,
      height: 28,
      align: :center
  end

  def draw_footer(doc)
    doc.stroke_color BLACK
    doc.line_width 0.6
    doc.stroke_horizontal_line 10.0, PAGE_WIDTH_PT - 10.0, at: 20.0

    doc.fill_color BLACK
    doc.font "Helvetica", style: :bold, size: 6.8
    doc.text_box "Please wear this visitor badge visibly while on campus.",
      at: [ 10.0, 15.0 ],
      width: PAGE_WIDTH_PT - 20.0,
      height: 10,
      align: :center
  end

  def pdf_safe(value)
    value.to_s.strip.encode("Windows-1252", invalid: :replace, undef: :replace, replace: "").encode("UTF-8")
  end
end
