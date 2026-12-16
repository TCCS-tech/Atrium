require "prawn"
require "stringio"

Prawn::Fonts::AFM.hide_m17n_warning = true

class BadgePdfGenerator
  # Brother DK-1234 Die-Cut Name Badge Labels: 60mm x 86mm (printed landscape: 86mm x 60mm)
  MM_TO_PT = 72.0 / 25.4
  PAGE_WIDTH_PT = (86.0 * MM_TO_PT).round(2)   # 243.78 pt
  PAGE_HEIGHT_PT = (60.0 * MM_TO_PT).round(2)  # 170.08 pt

  NAVY = "1B365D"
  RED = "B91C1C"
  DARK_TEXT = "111827"
  MUTED_TEXT = "4B5563"
  LIGHT_BG = "F3F4F6"
  BORDER = "D1D5DB"

  def self.render(visit)
    new(
      full_name: visit.visitor.full_name,
      initials: "#{visit.visitor.firstname.to_s.first}#{visit.visitor.lastname.to_s.first}".upcase,
      user_type: visit.visitor.user_type.to_s.upcase,
      company: visit.visitor.company,
      checked_in_at: visit.checked_in_at || visit.created_at || Time.zone.now,
      location: visit.location,
      photo_io: extract_photo_io(visit.visitor)
    ).render
  end

  def self.render_test(location:)
    new(
      full_name: "Test Visitor Badge",
      initials: "OK",
      user_type: "TEST",
      company: "Brother QL-820 / DK-1234",
      checked_in_at: Time.zone.now,
      location: location,
      photo_io: nil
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

  def initialize(full_name:, initials:, user_type:, company:, checked_in_at:, location:, photo_io:)
    @full_name = pdf_safe(full_name)
    @initials = pdf_safe(initials).presence || "V"
    @user_type = pdf_safe(user_type).presence || "VISITOR"
    @company = pdf_safe(company).presence
    @checked_in_at = checked_in_at || Time.zone.now
    @location = pdf_safe(location).presence
    @photo_io = photo_io
  end

  def render
    doc = Prawn::Document.new(
      page_size: [ PAGE_WIDTH_PT, PAGE_HEIGHT_PT ],
      margin: 0
    )

    draw_header(doc)
    draw_body(doc)
    draw_footer(doc)

    doc.render
  end

  private

  def draw_header(doc)
    header_height = 36.0
    header_top = PAGE_HEIGHT_PT

    doc.fill_color NAVY
    doc.fill_rectangle [ 0, header_top ], PAGE_WIDTH_PT, header_height

    doc.fill_color RED
    doc.fill_rectangle [ 0, header_top - header_height ], PAGE_WIDTH_PT, 2.5

    logo_path = Rails.root.join("app/assets/images/tccs-logo.png")
    text_left = 10.0

    if logo_path.exist?
      doc.fill_color "FFFFFF"
      doc.fill_rounded_rectangle [ 8, header_top - 6 ], 24, 24, 3
      doc.image logo_path.to_s, at: [ 10, header_top - 8 ], fit: [ 20, 20 ]
      text_left = 38.0
    end

    doc.fill_color "FFFFFF"
    doc.font "Helvetica", style: :bold, size: 7.5
    doc.text_box "TRI-CITY CHRISTIAN SCHOOL",
      at: [ text_left, header_top - 8 ],
      width: 138,
      height: 11,
      overflow: :shrink_to_fit,
      min_font_size: 6

    doc.font "Helvetica", style: :normal, size: 6
    doc.text_box "CAMPUS VISITOR PASS",
      at: [ text_left, header_top - 20 ],
      width: 138,
      height: 10

    # Visitor type pill on right
    pill_w = 54.0
    pill_h = 15.0
    pill_x = PAGE_WIDTH_PT - pill_w - 8.0
    pill_y = header_top - 10.5

    doc.fill_color RED
    doc.fill_rounded_rectangle [ pill_x, pill_y ], pill_w, pill_h, 3
    doc.fill_color "FFFFFF"
    doc.font "Helvetica", style: :bold, size: 6.5
    doc.text_box @user_type,
      at: [ pill_x, pill_y - 3.5 ],
      width: pill_w,
      height: pill_h - 3,
      align: :center,
      overflow: :shrink_to_fit,
      min_font_size: 5
  end

  def draw_body(doc)
    body_top = PAGE_HEIGHT_PT - 46.0
    photo_x = 10.0
    photo_w = 68.0
    photo_h = 84.0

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

    doc.stroke_color NAVY
    doc.line_width 1.0
    doc.stroke_rectangle [ photo_x, body_top ], photo_w, photo_h

    # Visitor details on right
    info_x = photo_x + photo_w + 10.0
    info_w = PAGE_WIDTH_PT - info_x - 10.0

    doc.fill_color NAVY
    doc.font "Helvetica", style: :bold, size: 14
    doc.text_box @full_name,
      at: [ info_x, body_top ],
      width: info_w,
      height: 34,
      leading: 1.5,
      overflow: :shrink_to_fit,
      min_font_size: 8.5

    cursor_y = body_top - 36.0

    if @company.present?
      doc.fill_color MUTED_TEXT
      doc.font "Helvetica", style: :normal, size: 8
      doc.text_box @company,
        at: [ info_x, cursor_y ],
        width: info_w,
        height: 12,
        overflow: :truncate
      cursor_y -= 14.0
    end

    doc.stroke_color BORDER
    doc.line_width 0.6
    doc.stroke_horizontal_line info_x, PAGE_WIDTH_PT - 10.0, at: cursor_y
    cursor_y -= 6.0

    doc.fill_color DARK_TEXT
    doc.font "Helvetica", style: :bold, size: 9
    doc.text_box @checked_in_at.strftime("%a, %b %-d, %Y"),
      at: [ info_x, cursor_y ],
      width: info_w,
      height: 12
    cursor_y -= 13.0

    time_line = "In: #{@checked_in_at.strftime('%-I:%M %p %Z')}"
    time_line = "#{time_line} | #{@location.titleize}" if @location.present?

    doc.fill_color MUTED_TEXT
    doc.font "Helvetica", style: :normal, size: 7.5
    doc.text_box time_line,
      at: [ info_x, cursor_y ],
      width: info_w,
      height: 18,
      overflow: :shrink_to_fit,
      min_font_size: 6.5
  end

  def draw_initials_box(doc, x, top, width, height)
    doc.fill_color LIGHT_BG
    doc.fill_rectangle [ x, top ], width, height
    doc.fill_color MUTED_TEXT
    doc.font "Helvetica", style: :bold, size: 22
    doc.text_box @initials,
      at: [ x, top - (height / 2.0) + 12 ],
      width: width,
      height: 28,
      align: :center
  end

  def draw_footer(doc)
    doc.stroke_color BORDER
    doc.line_width 0.5
    doc.stroke_horizontal_line 10.0, PAGE_WIDTH_PT - 10.0, at: 20.0

    doc.fill_color MUTED_TEXT
    doc.font "Helvetica", style: :normal, size: 6.5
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
