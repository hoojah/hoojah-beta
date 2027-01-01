require "rails_helper"

RSpec.describe LinkUnfurler do
  let(:png) { Rails.root.join("public/favicon-32x32.png").binread }

  def page(body, content_type: "text/html", charset: nil, url: "https://www.example.com/a/b")
    PublicHttpClient::Response.new(uri: URI(url), content_type:, charset:, body: body.b)
  end

  def unfurl(response) = allow(PublicHttpClient).to(receive(:get).and_return(response)) && described_class.call("https://t.co/x")

  it "prefers Open Graph tags and squishes their text" do
    result = unfurl(page(<<~HTML))
      <title>Fallback</title>
      <meta property="og:title" content="  Rail &amp;
        road "><meta property="og:description" content="About trains">
    HTML
    expect(result).to have_attributes(title: "Rail & road", description: "About trains", image: nil)
  end

  it "falls back to <title> and the plain description" do
    result = unfurl(page(%(<title>Plain</title><meta name="description" content="Words">)))
    expect(result).to have_attributes(title: "Plain", description: "Words")
  end

  it "names the host the request ended on, whatever the page claims" do
    result = unfurl(page(%(<title>Bank</title><meta property="og:url" content="https://maybank.com"><meta property="og:site_name" content="Maybank">)))
    expect(result.host).to eq("example.com")
  end

  it "decodes declared and sniffed charsets" do
    latin = "<title>Caf\xE9</title>".b
    expect(unfurl(page(latin, charset: "iso-8859-1")).title).to eq("Café")
    expect(unfurl(page(%(<meta charset="iso-8859-1">).b + latin)).title).to eq("Café")
    expect(unfurl(page("<title>Café</title>", charset: "no-such-charset")).title).to be_present
  end

  it "returns nil for non-HTML, an untitled page, and an unreachable one" do
    expect(unfurl(page("%PDF", content_type: "application/pdf"))).to be_nil
    expect(unfurl(page("<p>hi</p>"))).to be_nil
    allow(PublicHttpClient).to receive(:get).and_raise(PublicHttpClient::Error, "down")
    expect(described_class.call("https://example.com")).to be_nil
  end

  describe "image" do
    let(:html) { page(%(<title>T</title><meta property="og:image" content="/img.png">)) }

    def unfurl_with_image(body)
      allow(PublicHttpClient).to receive(:get).and_return(html)
      allow(PublicHttpClient).to receive(:get).with("https://www.example.com/img.png", any_args)
        .and_return(page(body, content_type: "image/png"))
      described_class.call("https://example.com")
    end

    it "resolves a relative image and types it from its bytes" do
      expect(unfurl_with_image(png).image).to have_attributes(content_type: "image/png", body: png)
    end

    it "keeps the card but drops an SVG or HTML posing as a PNG" do
      ["<svg xmlns='http://www.w3.org/2000/svg'></svg>", "<html><script>1</script></html>"].each do |fake|
        expect(unfurl_with_image(fake)).to have_attributes(title: "T", image: nil)
      end
    end
  end
end
