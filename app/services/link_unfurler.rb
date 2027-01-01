# Turns a URL into the facts an info card shows: Open Graph tags first, then Twitter card
# tags, then plain HTML <title>/description. Returns nil when the page has nothing worth a
# card (not HTML, no title, unreachable); the link then simply stays a link.
#
# Everything here is text the linked page chose, so it is stored as plain text and escaped
# by ERB. `host` is the exception that matters: it is where the request actually ENDED UP
# after redirects, never og:url or og:site_name, so a card cannot claim to be another site.
class LinkUnfurler
  Result = Data.define(:host, :title, :description, :image)
  Image = Data.define(:body, :content_type)

  MAX_HTML_BYTES = 2.megabytes
  # Same cap as an uploaded hoojah image. GIF pages (Tenor) routinely serve 3-4 MB.
  MAX_IMAGE_BYTES = Hujah::MAX_IMAGE_BYTES
  TITLE_MAX = 200
  DESCRIPTION_MAX = 300

  def self.call(url) = new(url).call

  def initialize(url)
    @url = url
  end

  def call
    page = PublicHttpClient.get(@url, max_bytes: MAX_HTML_BYTES, accept: "text/html,application/xhtml+xml")
    return unless page.content_type.in?(%w[text/html application/xhtml+xml])

    document = parse(page)
    title = text(meta(document, "og:title", "twitter:title") || document.at_css("title")&.text, TITLE_MAX)
    return if title.blank?

    Result.new(
      host: page.uri.hostname.delete_prefix("www."),
      title:,
      description: text(meta(document, "og:description", "twitter:description", "description"), DESCRIPTION_MAX),
      image: fetch_image(page.uri, meta(document, "og:image:secure_url", "og:image", "og:image:url", "twitter:image"))
    )
  rescue PublicHttpClient::Error => e
    Rails.logger.info("LinkUnfurler: no preview (#{e.message})")
    nil
  end

  private

  # A declared charset wins; otherwise the binary string makes Nokogiri sniff the BOM and
  # <meta charset>. ArgumentError is how it refuses pathologically nested markup.
  def parse(page)
    encoding = page.charset && Encoding.find(page.charset.delete(%("'))) rescue nil # standard:disable Style/RescueModifier
    html = encoding ? page.body.dup.force_encoding(encoding).encode("UTF-8", invalid: :replace, undef: :replace) : page.body
    Nokogiri::HTML5(html)
  rescue ArgumentError, EncodingError => e
    raise PublicHttpClient::Error, "unparseable HTML: #{e.message}"
  end

  # Sites use property= and name= interchangeably for these.
  def meta(document, *names)
    names.each do |name|
      content = document.at_css(%(meta[property="#{name}"], meta[name="#{name}"]))&.[]("content")
      return content if content.present?
    end
    nil
  end

  def text(value, limit) = value.to_s.scrub("").delete("\u0000").squish.truncate(limit).presence

  # The image is copied, not hotlinked: a hotlink would hand every reader's IP address to
  # the linked site, needs the CSP opened to all hosts, and breaks when the site moves it.
  # The type comes from the bytes, not the response header, and SVG is not in the list. A
  # bad image costs the card its thumbnail, never the card.
  def fetch_image(base, source)
    return if source.blank?
    body = PublicHttpClient.get(URI.join(base, source.strip).to_s,
      max_bytes: MAX_IMAGE_BYTES, overflow: :reject, accept: "image/*").body
    content_type = Marcel::MimeType.for(StringIO.new(body))
    Image.new(body:, content_type:) if content_type.in?(Hujah::ALLOWED_IMAGE_TYPES)
  rescue PublicHttpClient::Error, URI::Error => e
    Rails.logger.info("LinkUnfurler: no image (#{e.message})")
    nil
  end
end
