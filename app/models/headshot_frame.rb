# frozen_string_literal: true

# The part of a headshot that is shown: a frame 4 wide by 5 tall over the
# picture, in the picture's own pixels. The whole picture stays saved, so a
# frame can be moved again any time.
#
# CocoScout places one by itself when a headshot is added, and the performer
# can move it in My profile ("Move it in its frame"). Without one a headshot
# is cut from the middle wherever it is shown, which takes the person out of
# a wide picture they stand to one side of, and the top of the head off a
# tall one.
class HeadshotFrame
  SHAPE = Rational(4, 5)
  # The closest a performer can zoom in: this much of the widest frame the picture holds.
  CLOSEST = 0.3
  # A picture this near to the frame's own shape is shown whole, with no frame.
  NEAR_ENOUGH = 0.98

  # How far down a tall picture the frame CocoScout places may go: this much of what is cut off.
  LOWEST = 0.25

  attr_reader :left, :top, :width, :height, :of_width, :of_height

  def initialize(left:, top:, width:, of_width:, of_height:, by_hand: false)
    @of_width = Integer(of_width)
    @of_height = Integer(of_height)
    raise ArgumentError, "a picture has a width and a height" unless @of_width.positive? && @of_height.positive?

    widest = self.class.widest(@of_width, @of_height)
    @width = Float(width).clamp(widest * CLOSEST, widest).floor.clamp(1, @of_width)
    @height = (@width / SHAPE).floor.clamp(1, @of_height)
    @left = Float(left).round.clamp(0, @of_width - @width)
    @top = Float(top).round.clamp(0, @of_height - @height)
    @by_hand = by_hand ? true : false
  end

  # The performer placed it themself.
  def by_hand? = @by_hand

  # For libvips: left, top, width, height.
  def crop = [ left, top, width, height ]

  # As parts of the picture, whatever size it is drawn at.
  def share
    { left: left / of_width.to_f, top: top / of_height.to_f, width: width / of_width.to_f }
  end

  def to_h
    { "left" => left, "top" => top, "width" => width, "of_width" => of_width, "of_height" => of_height, "by_hand" => by_hand? }
  end

  class << self
    # The width of the widest frame a picture holds.
    def widest(of_width, of_height) = [ of_width, of_height * SHAPE ].min.to_f

    def from_h(saved)
      return nil if saved.blank?

      new(**saved.symbolize_keys.slice(:left, :top, :width, :of_width, :of_height, :by_hand))
    rescue ArgumentError, TypeError, FloatDomainError
      nil
    end

    # The performer's own: where its corner is and how wide it is, each as a
    # part of the picture (0 to 1). Nil for anything that is not a number.
    def by_hand(left:, top:, width:, of_width:, of_height:)
      left, top, width = [ left, top, width ].map { |part| Float(part) }
      return nil unless [ left, top, width ].all?(&:finite?)

      new(left: left * of_width, top: top * of_height, width: width * of_width, of_width: of_width, of_height: of_height, by_hand: true)
    rescue ArgumentError, TypeError
      nil
    end

    # The widest frame the picture holds, with the person in it. libvips
    # finds the part of a picture the eye goes to (skin, strong color, and
    # detail). In a tall picture that can be a bright shirt, so the frame
    # stays near the top, where the face is: at most a quarter of the way
    # down from it, half as far as the middle, where it was cut before.
    #
    # Nil for a picture that is near the frame's shape already, or that
    # can't be read. path: the picture on this machine.
    def place(path)
      small = Vips::Image.thumbnail(path.to_s, 480, height: 480, size: :down)
      of_width, of_height = size_of(path)
      widest = widest(of_width, of_height)
      return nil if widest / of_width >= NEAR_ENOUGH && widest / SHAPE / of_height >= NEAR_ENOUGH

      scale = of_width / small.width.to_f
      small_width = (widest / scale).floor.clamp(1, small.width)
      small_height = (widest / SHAPE / scale).floor.clamp(1, small.height)
      small = small.flatten if small.has_alpha?
      found = small.smartcrop(small_width, small_height, interesting: :attention)
      # smartcrop leaves where it cut as the piece's own offset, below zero.
      left = -found.xoffset * scale
      top = [ -found.yoffset * scale, (of_height - (widest / SHAPE)) * LOWEST ].min

      new(left: left, top: top, width: widest, of_width: of_width, of_height: of_height)
    rescue Vips::Error, ArgumentError => error
      Rails.logger.info("HeadshotFrame: a headshot could not be placed (#{error.class})")
      nil
    end

    # A picture's size as it is seen, however the camera was held.
    def size_of(path)
      picture = Vips::Image.new_from_file(path.to_s)
      turned = picture.get_typeof("orientation").positive? && picture.get("orientation").to_i.between?(5, 8)
      turned ? [ picture.height, picture.width ] : [ picture.width, picture.height ]
    end
  end
end
