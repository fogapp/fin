require "rails_helper"

RSpec.describe InstanceAddress do
  def unconfigured(&) = with_env("FIN_WEBAUTHN_ORIGINS" => nil, "FIN_WEBAUTHN_RP_ID" => nil, &)

  it "prefers the first usable configured origin" do
    with_env("FIN_WEBAUTHN_ORIGINS" => "junk, https://fin.example.com ,https://other.example", "FIN_WEBAUTHN_RP_ID" => "rp.example") do
      Current.request_origin = "http://fin:3000"
      expect(described_class.origin).to eq("https://fin.example.com")
      expect(described_class.url("/transactions/1")).to eq("https://fin.example.com/transactions/1")
    end
  end

  it "falls back to the relying-party host over https" do
    with_env("FIN_WEBAUTHN_ORIGINS" => nil, "FIN_WEBAUTHN_RP_ID" => "fin.example.com") do
      expect(described_class.configured_origin).to eq("https://fin.example.com")
    end
  end

  it "uses the request's address when nothing is configured" do
    unconfigured do
      Current.request_origin = "http://localhost:3001"
      expect(described_class.configured_origin).to be_nil
      expect(described_class.url("transactions/1")).to eq("http://localhost:3001/transactions/1")
    end
  end

  it "leaves the path alone when there is no address at all" do
    unconfigured { expect(described_class.url("/transactions/1")).to eq("/transactions/1") }
  end

  it "still gives fog events an absolute link only when an address is configured" do
    unconfigured do
      Current.request_origin = "http://fin:3000"
      expect(FogEvents.link("/budget")).to be_nil
    end
    with_env("FIN_WEBAUTHN_ORIGINS" => "https://fin.example.com") do
      expect(FogEvents.link("/budget")).to eq("https://fin.example.com/budget")
    end
  end
end
