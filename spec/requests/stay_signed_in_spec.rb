require "rails_helper"

# The stay-signed-in policy (2026-12): "Remember me" ticked by default, a one-year
# sliding remember cookie, signing out on one device leaves the others alone, and
# "Sign out of all other devices" is the explicit way to revoke the rest.
RSpec.describe "Staying signed in", type: :request do
  let(:user) { create(:user, password: "hoojah88") }
  let(:remember_key) { "remember_user_token" }

  # Several examples log in more than once; start each from an empty login throttle.
  before { Rack::Attack.reset! }

  def log_in(remember: "1")
    post user_session_path, params: {user: {email: user.email, password: "hoojah88", remember_me: remember}}
    expect(response).to have_http_status(:see_other).or have_http_status(:found)
  end

  # A brand-new integration session (empty cookie jar: no session cookie) holding only
  # the given remember cookie. That's another device, or the same installed PWA after
  # iOS has dropped its session cookie.
  def fresh_device_with(remember_cookie)
    reset!
    cookies[remember_key] = remember_cookie
  end

  def signed_in?
    get "/dashboard" # members-only
    response.status == 200
  end

  describe "the login form" do
    it "ticks Remember me by default" do
      get new_user_session_path
      expect(response.body).to match(/<input[^>]*checked="checked"[^>]*name="user\[remember_me\]"|<input[^>]*name="user\[remember_me\]"[^>]*checked="checked"/)
    end
  end

  describe "the remember cookie" do
    it "is issued when Remember me is ticked, and restores a session on its own" do
      log_in(remember: "1")
      token = cookies[remember_key]
      expect(token).to be_present

      fresh_device_with(token)
      expect(signed_in?).to be(true)
    end

    it "is not issued when Remember me is unticked" do
      log_in(remember: "0")
      expect(cookies[remember_key]).to be_blank
    end

    it "lasts a year and slides forward on use" do
      expect(Devise.remember_for).to eq(1.year)
      expect(Devise.extend_remember_period).to be(true)
    end
  end

  describe "signing out on one device" do
    it "leaves another device's remember cookie valid" do
      log_in
      other_device_token = cookies[remember_key]

      # Sign in on a second device, then sign out there.
      reset!
      log_in
      delete destroy_user_session_path

      fresh_device_with(other_device_token)
      expect(signed_in?).to be(true)
    end
  end

  describe "DELETE /settings/sessions (sign out of all other devices)" do
    it "revokes other devices' remember cookies but keeps this device signed in" do
      log_in
      other_device_token = cookies[remember_key]

      reset!
      log_in
      delete device_sessions_path
      expect(response).to redirect_to(edit_user_registration_path)
      this_device_token = cookies[remember_key]

      # This device: still signed in on its session, and its re-issued cookie works.
      expect(signed_in?).to be(true)
      fresh_device_with(this_device_token)
      expect(signed_in?).to be(true)

      # The other device: its old cookie no longer authenticates.
      fresh_device_with(other_device_token)
      expect(signed_in?).to be(false)
    end

    it "also ends other devices' live sessions, not just their remember cookies" do
      log_in(remember: "0")
      expect(signed_in?).to be(true)

      user.rotate_session_token! # what another device's click does

      expect(signed_in?).to be(false)
    end

    it "does not issue a remember cookie to a device that never had one" do
      log_in(remember: "0")
      delete device_sessions_path
      expect(cookies[remember_key]).to be_blank
      expect(signed_in?).to be(true)
    end

    it "requires sign-in" do
      delete device_sessions_path
      expect(response).to redirect_to(new_user_session_path)
    end
  end

  describe "User#authenticatable_salt" do
    it "is exactly Devise's own until a session token is set, so the column logged nobody out" do
      expect(user.session_token).to be_nil
      expect(user.authenticatable_salt).to eq(user.encrypted_password[0, 29])
    end

    # Production outage, 2026-12-19: the code reached production before its migration,
    # and every sign-in (email and Google) 500'd with NameError on session_token, because
    # Devise reads authenticatable_salt both to store the session and to write the
    # remember cookie. Sign-in must not depend on this column existing.
    it "falls back to Devise's own salt when the session_token column is missing" do
      allow(user).to receive(:has_attribute?).and_call_original
      allow(user).to receive(:has_attribute?).with(:session_token).and_return(false)
      allow(user).to receive(:session_token).and_raise(NameError, "undefined local variable or method 'session_token'")

      expect(user.authenticatable_salt).to eq(user.encrypted_password[0, 29])
      expect { User.serialize_into_cookie(user) }.not_to raise_error
    end

    it "changes when the session token rotates" do
      before = user.authenticatable_salt
      user.rotate_session_token!
      expect(user.authenticatable_salt).not_to eq(before)
    end
  end

  describe "a stale CSRF token" do
    around do |example|
      original = ActionController::Base.allow_forgery_protection
      ActionController::Base.allow_forgery_protection = true
      example.run
    ensure
      ActionController::Base.allow_forgery_protection = original
    end

    it "bounces an HTML form back to the page with a retry message instead of a 422" do
      post user_session_path,
        params: {authenticity_token: "stale", user: {email: user.email, password: "hoojah88"}},
        headers: {"HTTP_REFERER" => "http://www.example.com/login"}
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to("http://www.example.com/login")
      expect(flash[:alert]).to include("try again")
    end

    it "does the same for a Turbo Stream submission" do
      post user_session_path,
        params: {authenticity_token: "stale", user: {email: user.email, password: "hoojah88"}},
        headers: {"Accept" => "text/vnd.turbo-stream.html, text/html"}
      expect(response).to have_http_status(:see_other)
    end

    it "never follows a foreign Referer" do
      post user_session_path,
        params: {authenticity_token: "stale"},
        headers: {"HTTP_REFERER" => "https://evil.example/phish"}
      expect(response).to redirect_to(root_path)
    end

    it "still fails JSON requests outright (exceptions_app renders the 422 in production)" do
      expect {
        post passkey_options_path, headers: {"Accept" => "application/json"}
      }.to raise_error(ActionController::InvalidAuthenticityToken)
    end
  end
end
