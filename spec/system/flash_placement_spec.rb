require "rails_helper"

# Regression: the flash used to render in the layout BEFORE the page's fixed navbar, so
# the bar (fixed, top-0, 56px) painted over the banner, and the navbar's 56px spacer then
# sat between the banner and the body as a large gap. The navbar now renders the flash
# itself, after its spacer.
RSpec.describe "Flash placement under the fixed navbar", type: :system, js: true do
  it "shows the banner below the navbar, once, close to the page body" do
    # Editing someone else's hoojah is refused by Pundit, which redirects to the feed
    # (no referer) with an alert. Any flash on a navbar page would do.
    hujah = create(:hujah, user: create(:user))
    login_as_system(create(:user))
    visit "/hoojah/#{hujah.slug}/edit"

    expect(page).to have_css("[data-flash='alert']", text: "Not allowed.", count: 1)

    nav_bottom = page.evaluate_script("document.querySelector('nav').getBoundingClientRect().bottom")
    flash_rect = page.evaluate_script("document.querySelector('[data-flash]').getBoundingClientRect().toJSON()")
    main_top = page.evaluate_script("document.querySelector('main').getBoundingClientRect().top")

    expect(flash_rect["top"]).to be >= nav_bottom
    # Only the page's own top padding separates the banner from the body.
    expect(main_top - flash_rect["bottom"]).to be < 32
  end
end
