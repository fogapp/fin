# typed: false
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "POST /api/v1/setup/restore", type: :request do
  after { FileUtils.rm_rf(FogBackup::Staging.root) }

  # household_context seeds a user before every example; restore is a
  # fresh-instance-only surface.
  def make_fresh!
    Current.reset
    HouseholdMembership.delete_all
    User.delete_all
  end

  def artifact_upload(contents)
    file = Tempfile.new([ "artifact", ".tar" ])
    file.write(contents)
    file.flush
    Rack::Test::UploadedFile.new(file.path, "application/x-tar")
  end

  it "refuses once any user exists" do
    post "/api/v1/setup/restore", params: { artifact: artifact_upload("x") }
    expect(response).to have_http_status(:forbidden)
  end

  it "requires an artifact upload" do
    make_fresh!
    post "/api/v1/setup/restore"
    expect(response).to have_http_status(:bad_request)
  end

  it "rejects an unreadable artifact with the preflight and leaves nothing armed" do
    make_fresh!
    expect(FogBackup::Restart).not_to receive(:schedule!)

    post "/api/v1/setup/restore", params: { artifact: artifact_upload("not a tar") }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["errors"]).to be_present
    expect(response.parsed_body).to have_key("preflight")
    expect(FogBackup::Staging).not_to be_armed
    expect(FogBackup::Staging.pending_artifact).not_to exist
  end

  it "arms restore-on-boot and schedules the restart when the preflight passes" do
    make_fresh!
    allow(FogBackup::Preflight).to receive(:check)
      .and_return(FogBackup::Preflight::Result.new(errors: [], warnings: [], manifest: nil))
    allow(FogBackup::Serializer).to receive(:preflight_json).and_return({ ok: true })
    expect(FogBackup::Restart).to receive(:schedule!)

    post "/api/v1/setup/restore", params: { artifact: artifact_upload("artifact bytes"), confirm_identity: "true" }

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq("restarting" => true, "preflight" => { "ok" => true })
    expect(FogBackup::Staging).to be_armed
    expect(FogBackup::Staging.marker).to include("staged_by" => "setup-wizard", "confirm_identity" => true)
  end

  describe "an artifact downloaded with a passphrase" do
    let(:passphrase) { "a long household passphrase" }

    around { |example| Dir.mktmpdir { |dir| @dir = dir; example.run } }

    before do
      make_fresh!
      allow(FogBackup::Restart).to receive(:schedule!)
    end

    def sealed_upload(**options)
      sealed = encrypt_fog_artifact(build_fog_artifact(@dir), passphrase, **options)
      Rack::Test::UploadedFile.new(sealed.to_s, "application/octet-stream")
    end

    it "asks for the passphrase, staging nothing, when none is given" do
      post "/api/v1/setup/restore", params: { artifact: sealed_upload }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body).to include("passphrase_required" => true)
      expect(response.parsed_body["errors"].sole).to include("encrypted with a passphrase")
      expect(FogBackup::Staging).not_to be_armed
      expect(FogBackup::Staging.restore_root.children).to be_empty
    end

    it "refuses a wrong passphrase clearly and leaves nothing half-staged" do
      expect(FogBackup::Restart).not_to receive(:schedule!)

      post "/api/v1/setup/restore", params: { artifact: sealed_upload, passphrase: "not the passphrase" }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body).to include("passphrase_required" => true)
      expect(response.parsed_body["errors"].sole).to eq("That passphrase doesn't open this backup")
      expect(FogBackup::Staging).not_to be_armed
      expect(FogBackup::Staging.restore_root.children).to be_empty
    end

    it "refuses a damaged file without asking for the passphrase again" do
      sealed = encrypt_fog_artifact(build_fog_artifact(@dir), passphrase, chunk_bytes: 1024)
      bytes = sealed.binread
      bytes.setbyte(bytes.bytesize - 100, bytes.getbyte(bytes.bytesize - 100) ^ 0x01)
      sealed.binwrite(bytes)

      post "/api/v1/setup/restore",
        params: { artifact: Rack::Test::UploadedFile.new(sealed.to_s, "application/octet-stream"), passphrase: passphrase }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body).to include("passphrase_required" => false)
      expect(response.parsed_body["errors"].sole).to include("fails authentication")
      expect(FogBackup::Staging.restore_root.children).to be_empty
    end

    it "decrypts with the right passphrase, preflights the plain artifact and arms the restore" do
      plain = build_fog_artifact(@dir)

      post "/api/v1/setup/restore", params: { artifact: sealed_upload(chunk_bytes: 1024), passphrase: passphrase }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.dig("preflight", "ok")).to be(true)
      expect(FogBackup::Staging).to be_armed
      expect(FogBackup::Staging.pending_artifact.binread).to eq(plain.binread)
      expect(FogBackup::Staging.restore_root.children.map { |c| c.basename.to_s }).to contain_exactly("pending.tar", "pending.json")
    end

    it "restores a plain artifact exactly as before, ignoring a passphrase it doesn't need" do
      plain = build_fog_artifact(@dir)

      post "/api/v1/setup/restore",
        params: { artifact: Rack::Test::UploadedFile.new(plain.to_s, "application/x-tar"), passphrase: "unneeded passphrase" }

      expect(response).to have_http_status(:ok)
      expect(FogBackup::Staging).to be_armed
      expect(FogBackup::Staging.pending_artifact.binread).to eq(plain.binread)
    end
  end
end
