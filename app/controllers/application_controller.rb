class ApplicationController < ActionController::Base
  include Pundit::Authorization

  # Sets ActiveStorage::Current.url_options per request so an attached avatar rendered
  # through the Disk service (dev/test) can generate its URL. Harmless in production,
  # where Cloudinary URLs don't need it.
  include ActiveStorage::SetCurrent

  # CSRF is ON (Devise + Turbo). Api::V1::BaseController overrides the strategy for JSON clients.

  # Pagy ~> 43.6 exposes the `pagy(:countless, collection)` paginator via this mixin
  # (the reworked replacement for the classic `Pagy::Backend`).
  include Pagy::Method

  # All-or-nothing authorization: every non-Devise action must call `authorize`
  # or `skip_authorization` exactly once. Devise controllers are exempt so
  # login/signup/logout/password/account-update keep working.
  after_action :verify_authorized, unless: :devise_controller?

  rescue_from Pundit::NotAuthorizedError, with: :user_not_authorized

  # A stale CSRF token is almost never an attack in practice: it's a tab or installed
  # PWA resumed from the background holding a page rendered under a session that has
  # since been replaced (closed app, remember-cookie restore, sign-out elsewhere). The
  # branded 422 read as "you've been kicked out". For HTML/Turbo, bounce back to the
  # same page, which re-renders with a fresh token, and ask for a retry. Nothing was
  # written, so this is as safe as the 422. JSON (passkey fetches, any other client)
  # still gets the real error via exceptions_app.
  rescue_from ActionController::InvalidAuthenticityToken, with: :stale_form

  private

  def stale_form(exception)
    raise exception unless request.format.html? || request.format.turbo_stream?

    redirect_back fallback_location: root_path, status: :see_other,
      alert: "That page had been open a while. Please try again."
  end

  def user_not_authorized
    respond_to do |format|
      format.html { redirect_back fallback_location: root_path, alert: "Not allowed." }
      format.any { head :forbidden }
    end
  end
end
