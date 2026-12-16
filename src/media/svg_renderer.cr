require "base64"

@[Link(ldflags: "#{__DIR__}/../../native/dian_media/target/release/libdian_media.a")]
lib LibDianMedia
  STATUS_OK              = 0
  STATUS_INVALID_INPUT   = 1
  STATUS_INVALID_SVG     = 2
  STATUS_IMAGE_TOO_LARGE = 3
  STATUS_RENDER_FAILED   = 4

  struct RenderResult
    data : Pointer(UInt8)
    len : LibC::SizeT
    capacity : LibC::SizeT
    width : UInt32
    height : UInt32
    error : Pointer(LibC::Char)
  end

  fun render_svg_to_png = dian_render_svg_to_png(
    svg_ptr : Pointer(UInt8),
    svg_len : LibC::SizeT,
    font_paths_ptr : Pointer(Pointer(LibC::Char)),
    font_paths_len : LibC::SizeT,
    scale : Float64,
    max_pixels : UInt32,
    load_system_fonts : Bool,
    out_result : Pointer(RenderResult),
  ) : Int32

  fun free_render_result = dian_free_render_result(result : Pointer(RenderResult)) : Void
end

module Media
  class Error < Exception; end

  class InvalidOptionsError < Error; end

  class InvalidSvgError < Error; end

  class ImageTooLargeError < Error; end

  class RenderError < Error; end

  struct RenderedImage
    getter bytes : Bytes
    getter width : Int32
    getter height : Int32
    getter content_type : String

    def initialize(
      @bytes : Bytes,
      @width : Int32,
      @height : Int32,
      @content_type : String = "image/png",
    )
    end

    def to_base64_uri : String
      "base64://#{Base64.strict_encode(@bytes)}"
    end
  end

  module SvgRenderer
    abstract def render(
      svg : String,
      *,
      scale : Float64 = 1.0,
      fonts : Array(String) = [] of String,
    ) : RenderedImage
  end

  class ResvgRenderer
    include SvgRenderer

    DEFAULT_MAX_SVG_BYTES =        250_000
    DEFAULT_MAX_PIXELS    = 16_000_000_u32
    DEFAULT_MAX_SCALE     =            4.0
    DEFAULT_MAX_FONTS     =              8
    FONT_EXTENSIONS       = {".ttf", ".ttc", ".otf"}
    REMOTE_HREF_REGEX     = /(?:xlink:)?href\s*=\s*["']https?:\/\//i

    def initialize(
      @bundled_fonts_dir : Path = Marten.root.join("assets", "fonts"),
      @load_system_fonts : Bool = true,
      @max_svg_bytes : Int32 = DEFAULT_MAX_SVG_BYTES,
      @max_pixels : UInt32 = DEFAULT_MAX_PIXELS,
      @max_scale : Float64 = DEFAULT_MAX_SCALE,
      @max_fonts : Int32 = DEFAULT_MAX_FONTS,
    )
    end

    def render(
      svg : String,
      *,
      scale : Float64 = 1.0,
      fonts : Array(String) = [] of String,
    ) : RenderedImage
      validate_svg!(svg)
      validate_scale!(scale)
      font_paths = resolve_font_paths!(fonts)

      c_font_paths = font_paths.map(&.to_unsafe)
      font_paths_ptr = c_font_paths.empty? ? Pointer(Pointer(LibC::Char)).null : c_font_paths.to_unsafe

      result = LibDianMedia::RenderResult.new
      status = LibDianMedia.render_svg_to_png(
        svg.to_unsafe,
        svg.bytesize.to_u64,
        font_paths_ptr,
        c_font_paths.size.to_u64,
        scale,
        @max_pixels,
        @load_system_fonts,
        pointerof(result),
      )

      begin
        if status == LibDianMedia::STATUS_OK
          len = result.len.to_i
          png_bytes = Bytes.new(len)
          png_bytes.copy_from(result.data, len) if len > 0
          Log.debug { "rendered svg to png (size=#{result.width}x#{result.height}, bytes=#{len})" }
          RenderedImage.new(
            bytes: png_bytes,
            width: result.width.to_i,
            height: result.height.to_i,
          )
        else
          message = result.error.null? ? "SVG render failed (code=#{status})" : String.new(result.error)
          raise_for_status(status, message)
        end
      ensure
        LibDianMedia.free_render_result(pointerof(result))
      end
    end

    private def validate_svg!(svg : String) : Nil
      raise InvalidSvgError.new("SVG input is empty") if svg.bytesize == 0
      raise InvalidOptionsError.new("SVG exceeds max_svg_bytes (#{@max_svg_bytes})") if svg.bytesize > @max_svg_bytes
      raise InvalidOptionsError.new("Remote HTTP(S) references are not allowed in SVG") if svg.matches?(REMOTE_HREF_REGEX)
    end

    private def validate_scale!(scale : Float64) : Nil
      unless scale.finite? && scale > 0.0 && scale <= @max_scale
        raise InvalidOptionsError.new("Scale must be in (0, #{@max_scale}], got #{scale}")
      end
    end

    private def resolve_font_paths!(extra_fonts : Array(String)) : Array(String)
      extra_fonts.each do |path|
        raise InvalidOptionsError.new("Font file not found: #{path}") unless File.file?(path)
      end

      all_fonts = (bundled_font_paths + extra_fonts).uniq
      if all_fonts.size > @max_fonts
        raise InvalidOptionsError.new("Too many fonts (#{all_fonts.size} > #{@max_fonts})")
      end
      all_fonts
    end

    private def bundled_font_paths : Array(String)
      return [] of String unless Dir.exists?(@bundled_fonts_dir)

      Dir.children(@bundled_fonts_dir)
        .sort
        .compact_map do |entry|
          path = @bundled_fonts_dir.join(entry)
          next unless File.file?(path)
          next unless FONT_EXTENSIONS.includes?(path.extension.downcase)
          path.to_s
        end
    end

    private def raise_for_status(status : Int32, message : String) : NoReturn
      case status
      when LibDianMedia::STATUS_INVALID_INPUT
        raise InvalidOptionsError.new(message)
      when LibDianMedia::STATUS_INVALID_SVG
        raise InvalidSvgError.new(message)
      when LibDianMedia::STATUS_IMAGE_TOO_LARGE
        raise ImageTooLargeError.new(message)
      else
        raise RenderError.new(message)
      end
    end
  end
end
