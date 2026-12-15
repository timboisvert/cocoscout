# frozen_string_literal: true

# The part of a headshot that is shown: a frame 4 wide by 5 tall over the
# picture, in the picture's own pixels. The whole picture stays saved, so a
# frame can be moved again any time.
#
# A tall headshot gets one when it is added, at its top (.place), and the
# performer can move any headshot in My profile ("Move it in its frame").
# Without one a headshot is cut from the middle wherever it is shown.
class HeadshotFrame
  SHAPE = Rational(4, 5)
  # The closest a performer can zoom in: this much of the widest frame the picture holds.
  CLOSEST = 0.3
  # A picture this near to the frame's own shape is shown whole, with no frame.
  NEAR_ENOUGH = 0.98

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

    # Where CocoScout shows a new headshot from: the top of a tall picture,
    # since the middle takes the top of the head off. Nil for a wide or a
    # square one, which is shown from the middle, and for one that is near
    # the frame's shape already or can't be read.
    #
    # Nothing here looks for the person. libvips can guess where the eye goes
    # (smartcrop), and on real headshots (2026-12-15) that was worse than the
    # middle: of 30 wide ones it lost the face in 5, and the middle in none.
    # path: the picture on this machine.
    def place(path)
      of_width, of_height = size_of(path)
      return nil if of_width / SHAPE / of_height >= NEAR_ENOUGH

      new(left: 0, top: 0, width: of_width, of_width: of_width, of_height: of_height)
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
