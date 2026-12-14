# typed: strict
# frozen_string_literal: true

module FogBackup
  # Stages an artifact for restore-on-boot: the shared core of the setup
  # wizard's restore (POST /api/v1/setup/restore) and fog's machine surface
  # (POST /fog/restore). Moves an uploaded artifact into the staging path
  # (unless the caller says it was already placed there), preflights it, and
  # either arms restore-on-boot or — when the preflight refuses — disarms,
  # so a rejected artifact never sits staged where a later boot could
  # misread it as intentional.
  #
  # An artifact downloaded with a passphrase (Envelope) is decrypted here,
  # before preflight, and replaces the encrypted file at the staging path.
  # Without the passphrase, or with a wrong one, nothing is armed and
  # nothing is left staged: the result says a passphrase is required.
  #
  # Callers keep their own guards (fresh instance, upload present) and
  # response shapes; the returned preflight says which way it went.
  module StageRestore
    extend T::Sig

    #
    # `rp_id` is the host the staging request arrived on. It stands in for
    # the RP ID on an instance that doesn't configure one, and rides in the
    # marker so restore-on-boot judges identity the same way this call did.
    #
    # `passphrase` opens an encrypted artifact; a plain one ignores it.
    sig do
      params(upload: T.untyped, staged: T::Boolean, confirm: T::Boolean, staged_by: String, rp_id: T.nilable(String),
        passphrase: T.nilable(String)).returns(Preflight::Result)
    end
    def self.call(upload:, staged:, confirm:, staged_by:, rp_id: nil, passphrase: nil)
      Staging.restore_root.mkpath
      FileUtils.mv(upload.tempfile.path, Staging.pending_artifact.to_s) unless staged

      refused = unwrap(passphrase)
      if refused
        Staging.disarm!
        return refused
      end

      preflight = Preflight.check(artifact_path: Staging.pending_artifact, confirm_identity: confirm, rp_id: rp_id)
      if preflight.ok?
        Staging.arm!(confirm_identity: confirm, staged_by: staged_by, rp_id: rp_id)
      else
        Staging.disarm!
      end
      preflight
    end

    # Decrypts a passphrase-encrypted staged artifact in place. Nil when
    # there is nothing to decrypt or it decrypted; otherwise the refusal.
    sig { params(passphrase: T.nilable(String)).returns(T.nilable(Preflight::Result)) }
    def self.unwrap(passphrase)
      return nil unless Envelope.encrypted?(Staging.pending_artifact)

      if passphrase.blank?
        return refusal("This backup is encrypted with a passphrase. Enter the passphrase to restore it.")
      end

      Envelope.decrypt_file(source: Staging.pending_artifact, target: Staging.decrypted_artifact,
                            passphrase: passphrase)
      File.rename(Staging.decrypted_artifact, Staging.pending_artifact)
      nil
    rescue Envelope::WrongPassphrase => e
      refusal(e.message)
    rescue Envelope::Error => e
      refusal(e.message, passphrase_required: false)
    ensure
      FileUtils.rm_f(Staging.decrypted_artifact)
    end
    private_class_method :unwrap

    sig { params(message: String, passphrase_required: T::Boolean).returns(Preflight::Result) }
    def self.refusal(message, passphrase_required: true)
      Preflight::Result.new(errors: [ message ], warnings: [], manifest: nil, passphrase_required: passphrase_required)
    end
    private_class_method :refusal
  end
end
