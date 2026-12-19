require "rails_helper"

# Installable PWA basics (2026-12). Before this the manifest existed but nothing
# linked it, its name was blank, and it had no start_url/scope/id, so browsers
# would not offer to install the app.
RSpec.describe "PWA", type: :request do
  let(:manifest) { JSON.parse(Rails.public_path.join("site.webmanifest").read) }

  it "links the manifest and the install-related meta tags from every page" do
    get root_path
    html = response.body
    expect(html).to include('<link rel="manifest" href="/site.webmanifest">')
    expect(html).to include('<link rel="apple-touch-icon" sizes="180x180" href="/apple-touch-icon.png">')
    expect(html).to include('<meta name="apple-mobile-web-app-title" content="Hoojah">')
    expect(html).to match(/<meta name="theme-color" content="#ffffff"/)
    expect(html).to include("viewport-fit=cover")
  end

  it "has a manifest browsers will install" do
    expect(manifest).to include(
      "name" => "Hoojah", "short_name" => "Hoojah",
      "id" => "/", "start_url" => "/", "scope" => "/", "display" => "standalone"
    )
    sizes = manifest["icons"].map { |i| i["sizes"] }
    expect(sizes).to include("192x192", "512x512")
    expect(manifest["icons"].map { |i| i["purpose"] }).to include("maskable")
  end

  it "points only at icons that exist" do
    srcs = manifest["icons"].map { |i| i["src"] } +
      manifest["shortcuts"].flat_map { |s| s["icons"].map { |i| i["src"] } }
    srcs.uniq.each do |src|
      expect(Rails.public_path.join(src.delete_prefix("/"))).to exist
    end
  end

  it "only lists shortcuts that route" do
    manifest["shortcuts"].each do |shortcut|
      expect { Rails.application.routes.recognize_path(shortcut["url"]) }.not_to raise_error
    end
  end
end
