# The info card for one URL, shared by every hoojah that links to it: the page is fetched
# once, not once per post. Rows start `pending`; FetchLinkPreviewJob fills them in.
class LinkPreview < ApplicationRecord
  has_many :hujahs, dependent: :nullify
  has_one_attached :image

  enum :status, {pending: 0, fetched: 1, failed: 2}, default: :pending

  # Well under the ~2.7 kB Postgres allows in a btree entry (the unique index).
  MAX_URL_LENGTH = 2048

  # No uniqueness validation: the index enforces it, and two people posting the same new
  # link at once must reach find_or_create_by!'s RecordNotUnique retry, not RecordInvalid.
  validates :url, presence: true, length: {maximum: MAX_URL_LENGTH}

  # `raw` is the link as typed in the text; `url` is the canonical form rows are keyed on.
  Link = Data.define(:raw, :url)
  LINK_RE = %r{(?<![\w@/.])(?:https?://|www\.)[^\s<>"]+}i

  # The first link in `text` that can have a card, or nil.
  def self.extract(text)
    text.to_s.scan(LINK_RE) do |match|
      raw = trim_punctuation(match)
      url = canonicalize(raw)
      return Link.new(raw:, url:) if url
    end
    nil
  end

  def self.for_text(text)
    link = extract(text)
    find_or_create_by!(url: link.url) if link
  end

  # "(see https://example.com/a_(b))." → the sentence's own punctuation is not the link's.
  def self.trim_punctuation(raw)
    raw = raw.dup
    while raw.match?(%r{[^\p{Word}/=&#%+~$-]\z})
      break if raw.end_with?(")") && raw.count("(") >= raw.count(")")
      raw.chop!
    end
    raw
  end

  # nil for anything that should not be fetched. Links to this site get no card: the fetch
  # would freeze a copy of a hoojah that its author may later hide or a moderator remove.
  def self.canonicalize(raw)
    raw = "http://#{raw}" unless raw.match?(%r{\Ahttps?://}i)
    raw = raw.gsub(/[^[:ascii:]]/) { |char| ERB::Util.url_encode(char) }
    uri = URI.parse(raw).normalize
    return unless uri.is_a?(URI::HTTP) && uri.userinfo.nil? && PublicHttpClient::PORTS.include?(uri.port)
    return unless uri.host.to_s.include?(".") && uri.host != own_host
    uri.fragment = nil
    uri.to_s if uri.to_s.length <= MAX_URL_LENGTH
  rescue URI::Error
    nil
  end
  private_class_method :trim_punctuation, :canonicalize

  def self.own_host = Rails.application.config.action_mailer.default_url_options&.dig(:host)
  private_class_method :own_host

  def fetch_later_if_needed
    FetchLinkPreviewJob.perform_later(self) if needs_fetch?
  end

  # Failures are retried sooner: a page that was down may be back within the hour.
  def needs_fetch?
    pending? || fetched_at.nil? || fetched_at < (fetched? ? 7.days : 1.hour).ago
  end

  def fetch!
    result = LinkUnfurler.call(url)
    if result
      attach_image(result.image) if result.image
      update!(status: :fetched, host: result.host, title: result.title,
        description: result.description, fetched_at: Time.current)
      broadcast_card
    else
      # A refresh that fails keeps the card it already had.
      update!(status: fetched? ? :fetched : :failed, fetched_at: Time.current)
    end
  end

  # A class, not an id: several hoojahs on one page can share this preview.
  def dom_class = "link-preview-#{id}"

  private

  # Uploaded BEFORE it is attached, so a storage failure costs the card its picture, not the
  # whole card, and never leaves an attachment pointing at a file that is not there.
  def attach_image(source)
    extension = source.content_type.delete_prefix("image/")
    image.attach(ActiveStorage::Blob.create_and_upload!(io: StringIO.new(source.body),
      filename: "preview.#{extension}", content_type: source.content_type))
  rescue => e
    Rails.logger.error("LinkPreview #{id}: image not stored: #{e.class}: #{e.message}")
  end

  # Fills the empty placeholder on pages rendered while the fetch was still running.
  def broadcast_card
    Turbo::StreamsChannel.broadcast_replace_to(self, targets: ".#{dom_class}",
      partial: "link_previews/link_preview", locals: {link_preview: self})
  end
end
