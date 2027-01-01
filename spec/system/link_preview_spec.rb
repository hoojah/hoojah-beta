require "rails_helper"

RSpec.describe "Link preview", type: :system, js: true do
  include ActiveJob::TestHelper

  it "appears without a reload once the fetch finishes" do
    hujah = create(:hujah, body: "We should build it https://news.example.com/rail")
    login_as_system(create(:user))
    visit hujah_path(hujah.slug)
    expect(page).to have_css("turbo-cable-stream-source[connected]", visible: :all)
    expect(page).to have_no_css('[data-testid="link-preview"]')

    allow(LinkUnfurler).to receive(:call).and_return(
      LinkUnfurler::Result.new(host: "news.example.com", title: "Rail line approved", description: "Passed.",
        image: LinkUnfurler::Image.new(body: Rails.root.join("public/apple-touch-icon.png").binread, content_type: "image/png"))
    )
    hujah.link_preview.fetch!

    expect(page).to have_css('[data-testid="link-preview"]', text: "Rail line approved")
  end
end
