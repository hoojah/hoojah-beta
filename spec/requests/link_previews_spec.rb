require "rails_helper"

RSpec.describe "Link previews" do
  let(:author) { create(:user) }
  let(:hujah) { create(:hujah, user: author, body: "We should build it https://news.example.com/rail") }

  def fetch_card(**attrs)
    hujah.link_preview.update!(attributes_for(:link_preview, :fetched).except(:url).merge(attrs))
  end

  it "shows the card in place of the link on the feed, hoojah page, profile and as a response" do
    fetch_card
    parent = create(:hujah)
    create(:hujah, parent_id: parent.id, vote: 1, body: "Yes https://news.example.com/rail")

    [root_path, hujah_path(hujah.slug), "/u/#{author.username}", hujah_path(parent.slug)].each do |path|
      get path
      card = Nokogiri::HTML5(response.body).at_css('a[data-testid="link-preview"]')
      expect(card).to be_present, path
      expect(card["href"]).to eq("https://news.example.com/rail")
      expect(card["rel"]).to eq("noopener nofollow ugc")
      expect(card.text).to include("Rail line approved", "news.example.com")
      expect(response.body).not_to include(">https://news.example.com/rail</a>")
    end
  end

  it "escapes what the linked page supplied" do
    fetch_card(title: "<script>alert(1)</script>", description: %("><img src=x>))
    get hujah_path(hujah.slug)
    expect(response.body).to include("&lt;script&gt;alert(1)")
    expect(response.body).not_to include("<script>alert(1)", "<img src=x>")
  end

  it "keeps the plain link, with no card, while pending or after a failure" do
    %i[pending failed].each do |status|
      hujah.link_preview.update!(status:)
      get hujah_path(hujah.slug)
      expect(response.body).to include(">https://news.example.com/rail</a>")
      expect(response.body).not_to include('data-testid="link-preview"', "turbo-cable-stream-source")
    end
  end
end
