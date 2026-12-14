# typed: strict

# Where people reach this Fin in a browser, for the links Fin hands to
# other apps and to fog's event stream. On fog the address is configured:
# fog sets FIN_WEBAUTHN_ORIGINS and FIN_WEBAUTHN_RP_ID to the app's domain
# (INSTALL.md, "Running on fog"), and an app calling Fin over the fog
# network reaches it by a container name no browser can open. Without
# either, the address the current request came in on is the best there is.
module InstanceAddress
  extend T::Sig

  # The configured origin (scheme and host, no trailing slash), or nil when
  # nothing says what this instance's address is.
  sig { returns(T.nilable(String)) }
  def self.configured_origin
    origin = ENV["FIN_WEBAUTHN_ORIGINS"].to_s.split(",").map(&:strip).find { |o| o.match?(%r{\Ahttps?://[^/]+\z}) }
    origin || ENV["FIN_WEBAUTHN_RP_ID"].presence&.then { |host| "https://#{host}" }
  end

  # The configured origin, else the current request's (Current.request_origin,
  # set with the token's household), else nil.
  sig { returns(T.nilable(String)) }
  def self.origin
    configured_origin || Current.request_origin.presence
  end

  # An in-app path as an address a person can open. Without any origin to
  # put in front (a console, a job off fog) the path is returned as it is.
  sig { params(path: String).returns(String) }
  def self.url(path)
    "#{origin}#{path.start_with?('/') ? '' : '/'}#{path}"
  end
end
