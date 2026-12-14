# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :ticket, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc,
  # fog sign-in: the one-time handoff code, the sealed pending sign-in, and
  # the provider's authorization code on the callback.
  :handoff, :pending, /\Acode\z/,
  # A backup's encryption passphrase (Settings → Backup, the restore doors).
  :passphrase
]
