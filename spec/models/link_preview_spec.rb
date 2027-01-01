require "rails_helper"

RSpec.describe LinkPreview do
  include ActiveJob::TestHelper

  let(:png) { Rails.root.join("public/favicon-32x32.png").binread }
  let(:result) do
    LinkUnfurler::Result.new(host: "example.com", title: "T", description: "D",
      image: LinkUnfurler::Image.new(body: png, content_type: "image/png"))
  end

  describe ".extract" do
    {
      "see https://Example.com/A?b=1#frag now" => ["https://Example.com/A?b=1#frag", "https://example.com/A?b=1"],
      "Read this (https://example.com/a)." => ["https://example.com/a", "https://example.com/a"],
      "https://en.wikipedia.org/wiki/Foo_(bar)!" => ["https://en.wikipedia.org/wiki/Foo_(bar)", "https://en.wikipedia.org/wiki/Foo_(bar)"],
      "go to www.example.com, ok" => ["www.example.com", "http://www.example.com/"],
      "https://example.com/berita/négara" => ["https://example.com/berita/négara", "https://example.com/berita/n%C3%A9gara"],
      "http://localhost/x then https://example.com/y" => ["https://example.com/y", "https://example.com/y"]
    }.each do |text, (raw, url)|
      it("finds the link in #{text.inspect}") { expect(described_class.extract(text)).to have_attributes(raw:, url:) }
    end

    it "ignores text without a link that can have a card" do
      ["no link", "me@www.example.com", "ftp://example.com", "https://example.com:8080/", "https://u:p@example.com/",
        "https://example.com/#{"a" * 2100}", nil].each { |text| expect(described_class.extract(text)).to be_nil, text }
    end

    it "gives links to this site no card" do
      allow(Rails.application.config.action_mailer).to receive(:default_url_options).and_return(host: "hoojah.rudzainy.com")
      expect(described_class.extract("https://hoojah.rudzainy.com/hoojah/x")).to be_nil
    end
  end

  describe "#fetch!" do
    let(:preview) { create(:link_preview) }

    it "stores the card with its own copy of the image, and swaps it into open pages" do
      allow(LinkUnfurler).to receive(:call).with(preview.url).and_return(result)
      expect { preview.fetch! }.to have_broadcasted_to(preview.to_gid_param)
      expect(preview.reload).to have_attributes(status: "fetched", title: "T", host: "example.com")
      expect(preview.image.download).to eq(png)
    end

    it "still shows the card when the image cannot be stored" do
      allow(LinkUnfurler).to receive(:call).and_return(result)
      allow(ActiveStorage::Blob).to receive(:create_and_upload!).and_raise(Errno::ECONNREFUSED)
      preview.fetch!
      expect(preview.reload).to have_attributes(status: "fetched", title: "T")
      expect(preview.image).not_to be_attached
    end

    it "marks a dead link failed, but keeps an existing card when a refresh fails" do
      allow(LinkUnfurler).to receive(:call).and_return(nil)
      preview.fetch!
      expect(preview).to be_failed
      old = create(:link_preview, :fetched, fetched_at: 8.days.ago)
      old.fetch!
      expect(old.reload).to have_attributes(status: "fetched", title: "Rail line approved")
      expect(old).not_to be_needs_fetch
    end
  end

  it "fetches a shared link once, and again only when stale" do
    allow(LinkUnfurler).to receive(:call).and_return(result)
    preview = create(:link_preview)
    2.times { FetchLinkPreviewJob.perform_now(preview) }
    expect(LinkUnfurler).to have_received(:call).once
    preview.update!(fetched_at: 8.days.ago)
    FetchLinkPreviewJob.perform_now(preview)
    expect(LinkUnfurler).to have_received(:call).twice
  end

  describe "on a hoojah" do
    it "is assigned and fetched on create, shared by URL, and follows a body edit" do
      hujah = nil
      expect { hujah = create(:hujah, body: "Trains good https://example.com/a") }
        .to have_enqueued_job(FetchLinkPreviewJob)
      expect(hujah.link_preview).to be_pending
      expect(create(:hujah, body: "Trains bad https://example.com/a#x").link_preview).to eq(hujah.link_preview)

      hujah.update!(body: "Trains good https://example.com/b")
      expect(hujah.link_preview.url).to eq("https://example.com/b")
      hujah.update!(body: "Trains are good")
      expect(hujah.link_preview).to be_nil
    end

    it "does nothing for a hoojah without a link, or on a vote" do
      expect { create(:hujah) }.not_to have_enqueued_job(FetchLinkPreviewJob)
      hujah = create(:hujah, body: "Trains good https://example.com/a")
      expect { hujah.cast_vote(by: create(:user), choice: 1) }.not_to have_enqueued_job(FetchLinkPreviewJob)
    end

    it "drops only a trailing link from the displayed body, and only once the card exists" do
      hujah = create(:hujah, body: "Trains good https://example.com/a\n")
      expect(hujah.body_beside_link_preview).to eq(hujah.body)
      hujah.link_preview.update!(status: :fetched)
      expect(hujah.body_beside_link_preview).to eq("Trains good")
      hujah.body = "As https://example.com/a shows, trains"
      expect(hujah.body_beside_link_preview).to eq(hujah.body)
      hujah.body = "https://example.com/a"
      expect(hujah.body_beside_link_preview).to eq(hujah.body)
    end
  end
end
