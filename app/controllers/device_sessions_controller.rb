class DeviceSessionsController < ApplicationController
  # remember_me(resource) — Devise only mixes this into its own controllers.
  include Devise::Controllers::Rememberable

  before_action :authenticate_user!

  # "Sign out of all other devices". Sign-ins now last a year and signing out on one
  # device no longer touches the others (expire_all_remember_me_on_sign_out = false),
  # so this is the revocation path for a lost phone or a shared computer.
  #
  # Rotating User#session_token changes authenticatable_salt, which Devise uses to
  # check BOTH the session (warden's [id, salt]) and the remember cookie. Every
  # outstanding sign-in, this one included, stops validating at once. Then THIS
  # device is signed back in: bypass_sign_in re-stores the session under the new
  # salt without running sign-in callbacks, and the remember cookie is re-issued
  # only if this device had one, so an unticked "Remember me" stays unticked.
  #
  # Owner-only by construction (acts on current_user, no record in the URL), like
  # /blocks and /settings/passkeys, hence skip_authorization.
  def destroy
    skip_authorization
    remembered = cookies.signed["remember_user_token"].present?

    current_user.rotate_session_token!
    bypass_sign_in(current_user)
    remember_me(current_user) if remembered

    redirect_to edit_user_registration_path, status: :see_other,
      notice: "Signed out of all other devices."
  end
end
