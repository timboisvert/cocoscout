# frozen_string_literal: true

# Pictures to place a headshot in: a plain wall with someone in front of it.
module HeadshotPictures
  # size: [width, height]. at: the middle of the face. turned: the camera's
  # own note of how it was held (an EXIF orientation).
  def picture_of_someone(size:, at:, name: "headshot.jpg", turned: nil)
    width, height = size
    wall = Vips::Image.black(width, height, bands: 3).linear([ 1, 1, 1 ], [ 150, 152, 155 ]).cast(:uchar)
    face = wall.draw_circle([ 224, 172, 138 ], at[0], at[1], 90, fill: true)
    face = [ -35, 35 ].reduce(face) { |drawn, side| drawn.draw_circle([ 20, 20, 30 ], at[0] + side, at[1] - 15, 10, fill: true) }
    face = face.draw_rect([ 170, 40, 60 ], at[0] - 35, at[1] + 35, 70, 12, fill: true).copy(interpretation: :srgb)
    path = Rails.root.join("tmp", "#{SecureRandom.hex(6)}-#{name}").to_s
    pictures_made << path
    if turned
      face = face.mutate { |picture| picture.set_type!(GObject::GINT_TYPE, "orientation", turned) }
    end
    face.jpegsave(path)
    path
  end

  def pictures_made = (@pictures_made ||= [])
end

RSpec.configure do |config|
  config.include HeadshotPictures, :headshot_pictures
  config.after(:each, :headshot_pictures) { pictures_made.each { |path| File.delete(path) if File.exist?(path) } }
end
