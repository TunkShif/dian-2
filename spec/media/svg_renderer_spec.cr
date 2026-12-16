require "../spec_helper"

describe Media::ResvgRenderer do
  png_signature = Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

  it "renders a valid SVG to PNG bytes with scale applied" do
    svg = <<-SVG
      <svg xmlns="http://www.w3.org/2000/svg" width="120" height="40" viewBox="0 0 120 40">
        <rect width="120" height="40" rx="6" fill="#1b2838"/>
        <text x="12" y="25" fill="#ffffff" font-size="14">Steam 测试</text>
      </svg>
    SVG

    renderer = Media::ResvgRenderer.new(load_system_fonts: false)
    image = renderer.render(svg, scale: 2.0)

    image.width.should eq(240)
    image.height.should eq(80)
    image.content_type.should eq("image/png")
    image.bytes.size.should be > 8
    image.bytes[0, 8].should eq(png_signature)
    image.to_base64_uri.should start_with("base64://")
  end

  it "raises InvalidSvgError on empty or malformed SVG" do
    renderer = Media::ResvgRenderer.new(load_system_fonts: false)

    expect_raises(Media::InvalidSvgError) do
      renderer.render("")
    end

    expect_raises(Media::InvalidSvgError) do
      renderer.render("<not-an-svg>")
    end
  end

  it "raises ImageTooLargeError when scaled dimensions exceed max_pixels" do
    svg = %(<svg xmlns="http://www.w3.org/2000/svg" width="500" height="500"></svg>)
    renderer = Media::ResvgRenderer.new(load_system_fonts: false, max_pixels: 100_000_u32)

    expect_raises(Media::ImageTooLargeError) do
      renderer.render(svg)
    end
  end

  it "rejects SVGs with remote HTTP(S) href references" do
    svg = %(<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><image href="https://example.com/x.png"/></svg>)
    renderer = Media::ResvgRenderer.new(load_system_fonts: false)

    expect_raises(Media::InvalidOptionsError) do
      renderer.render(svg)
    end
  end
end
