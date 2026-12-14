require "rails_helper"

RSpec.describe MarketData::Calendar do
  def ny(*args) = Time.find_zone("America/New_York").local(*args)

  describe ".last_refresh_point" do
    it "is the evening point once a trading day's close has been published" do
      expect(described_class.last_refresh_point(ny(2026, 11, 19, 20, 0))).to eq(ny(2026, 11, 19, 17, 30))
    end

    it "is the morning point until then" do
      expect(described_class.last_refresh_point(ny(2026, 11, 19, 12, 0))).to eq(ny(2026, 11, 19, 6, 0))
    end

    it "stays at Saturday morning through the weekend and Monday's session for exchange-traded instruments" do
      saturday_morning = ny(2026, 11, 21, 6, 0)
      expect(described_class.last_refresh_point(ny(2026, 11, 22, 15, 0))).to eq(saturday_morning)
      expect(described_class.last_refresh_point(ny(2026, 11, 23, 12, 0))).to eq(saturday_morning)
    end

    it "keeps both daily points for crypto, weekends included" do
      expect(described_class.last_refresh_point(ny(2026, 11, 22, 15, 0), crypto: true)).to eq(ny(2026, 11, 22, 6, 0))
      expect(described_class.last_refresh_point(ny(2026, 11, 22, 19, 0), crypto: true)).to eq(ny(2026, 11, 22, 17, 30))
    end
  end

  describe ".expected_session_date" do
    it "is today once the close is published, the previous trading day before" do
      expect(described_class.expected_session_date(ny(2026, 11, 19, 20, 0))).to eq(Date.new(2026, 11, 19))
      expect(described_class.expected_session_date(ny(2026, 11, 19, 12, 0))).to eq(Date.new(2026, 11, 18))
    end

    it "is Friday all weekend and on Monday before the close" do
      expect(described_class.expected_session_date(ny(2026, 11, 22, 12, 0))).to eq(Date.new(2026, 11, 20))
      expect(described_class.expected_session_date(ny(2026, 11, 23, 12, 0))).to eq(Date.new(2026, 11, 20))
    end
  end

  describe ".quote_window?" do
    it "covers the session and a little after the close, on weekdays only" do
      expect(described_class.quote_window?(ny(2026, 11, 19, 9, 29))).to be(false)
      expect(described_class.quote_window?(ny(2026, 11, 19, 9, 30))).to be(true)
      expect(described_class.quote_window?(ny(2026, 11, 19, 16, 15))).to be(true)
      expect(described_class.quote_window?(ny(2026, 11, 19, 16, 30))).to be(false)
      expect(described_class.quote_window?(ny(2026, 11, 21, 12, 0))).to be(false)
    end
  end

  describe ".sessions_since" do
    it "counts the weekdays a price has missed" do
      friday = Date.new(2026, 11, 20)
      expect(described_class.sessions_since(friday, friday)).to eq(0)
      expect(described_class.sessions_since(friday, Date.new(2026, 11, 22))).to eq(0)
      expect(described_class.sessions_since(friday, Date.new(2026, 11, 23))).to eq(1)
      expect(described_class.sessions_since(friday, Date.new(2026, 11, 25))).to eq(3)
    end
  end
end
