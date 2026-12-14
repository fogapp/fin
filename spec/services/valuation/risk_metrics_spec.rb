require "rails_helper"

RSpec.describe Valuation::RiskMetrics do
  # Monday 2026-01-05 onward, weekdays only: dated returns as the
  # [previous date, date, return] triples PerformanceMetrics produces.
  def triples(returns, start: Date.new(2026, 1, 5))
    dates = [ start ]
    dates << dates.last.next_weekday while dates.size <= returns.size
    returns.each_with_index.map { |r, i| [ dates[i], dates[i + 1], r ] }
  end

  def risk(returns)
    dated = triples(returns)
    described_class.new(returns: dated, trading_returns: dated)
  end

  # Returns that walk the wealth index through `levels` (starting at 1.0).
  def returns_for(levels)
    ([ 1.0 ] + levels).each_cons(2).map { |a, b| (b / a) - 1.0 }
  end

  describe "#volatility" do
    it "annualizes the sample standard deviation of trading-day returns" do
      # ±1% alternating: mean 0, sample variance 20 × 0.0001 / 19, so
      # σ = √(0.0001 × 20/19 × 252) = 0.162869…
      returns = Array.new(20) { |i| i.even? ? 0.01 : -0.01 }
      expect(risk(returns).volatility).to be_within(1e-6).of(0.162869)
    end

    it "is zero for a constant return" do
      expect(risk(Array.new(25, 0.001)).volatility).to be_within(1e-12).of(0.0)
    end

    it "returns nil below 20 trading-day returns" do
      expect(risk(Array.new(19, 0.01)).volatility).to be_nil
    end
  end

  describe "#max_drawdown" do
    it "finds the deepest fall with its peak, trough and recovery" do
      # Index 1.0 → 1.1 → 0.88 → 0.99 → 1.1 → 1.21: a 20% fall from the
      # day-1 peak, bottoming on day 2, back at the peak on day 4.
      result = risk(returns_for([ 1.1, 0.88, 0.99, 1.1, 1.21 ]))
      dates  = triples(Array.new(5, 0.0)).map { |_, d, _| d }

      drawdown = result.max_drawdown
      expect(drawdown.depth).to be_within(1e-9).of(-0.2)
      expect(drawdown.peak_date).to eq(dates[0])
      expect(drawdown.trough_date).to eq(dates[1])
      expect(drawdown.recovery_date).to eq(dates[3])
      expect(result.current_drawdown).to be_within(1e-9).of(0.0)
    end

    it "leaves the recovery date nil while the index is below the peak" do
      # 1.0 → 1.2 → 0.9 → 1.0 → 1.05 → 1.08: down 25%, still 10% under.
      result = risk(returns_for([ 1.2, 0.9, 1.0, 1.05, 1.08 ]))

      expect(result.max_drawdown.depth).to be_within(1e-9).of(-0.25)
      expect(result.max_drawdown.recovery_date).to be_nil
      expect(result.current_drawdown).to be_within(1e-9).of(-0.1)
    end

    it "keeps the deeper of two drawdowns and dates its own peak" do
      # 1.0 → 0.9 (−10%) → 1.0 (recovered) → 1.1 → 0.77 (−30% from 1.1) → 0.8
      result = risk(returns_for([ 0.9, 1.0, 1.1, 0.77, 0.8 ]))
      dates  = triples(Array.new(5, 0.0)).map { |_, d, _| d }

      expect(result.max_drawdown.depth).to be_within(1e-9).of(-0.3)
      expect(result.max_drawdown.peak_date).to eq(dates[2])
      expect(result.max_drawdown.trough_date).to eq(dates[3])
    end

    it "measures a fall on the first day from the window's start" do
      result = risk(returns_for([ 0.95, 0.96, 0.97, 0.98, 0.99 ]))

      expect(result.max_drawdown.peak_date).to eq(Date.new(2026, 1, 5))
      expect(result.max_drawdown.depth).to be_within(1e-9).of(-0.05)
    end

    it "reports a zero-depth drawdown with no dates for a window that never fell" do
      drawdown = risk(Array.new(5, 0.01)).max_drawdown
      expect(drawdown.depth).to eq(0.0)
      expect(drawdown.peak_date).to be_nil
      expect(drawdown.recovery_date).to be_nil
    end

    it "returns nil below 5 daily returns" do
      result = risk([ 0.1, -0.2, 0.1, 0.05 ])
      expect(result.max_drawdown).to be_nil
      expect(result.current_drawdown).to be_nil
      expect(result.drawdown_series).to eq([])
    end
  end

  describe "#drawdown_series" do
    it "is each day's fall from the running peak, starting at zero" do
      series = risk(returns_for([ 1.1, 0.88, 0.99, 1.1, 1.21 ])).drawdown_series
      expect(series.map(&:last)).to match([ 0.0, 0.0, be_within(1e-9).of(-0.2), be_within(1e-9).of(-0.1), be_within(1e-9).of(0.0), 0.0 ])
    end
  end

  describe "#within" do
    it "recomputes over the returns dated inside the window" do
      result = risk(returns_for([ 0.5, 0.5, 0.6, 0.7, 0.8, 0.9, 1.0, 1.1 ]))
      dates  = triples(Array.new(8, 0.0)).map { |_, d, _| d }

      # From day 2 on the index only rises: no drawdown inside the window.
      later = result.within(dates[1], dates[7])
      expect(later.max_drawdown.depth).to eq(0.0)
    end
  end

  describe "with PerformanceMetrics returns" do
    def performance(values, flows = {})
      Valuation::PerformanceMetrics.new(values: values, flows: flows)
    end

    let(:days) { (0..6).map { |i| Date.new(2026, 1, 5) + i } } # Mon..Sun

    it "doesn't read a contribution as a recovery" do
      # Down 10%, then a 100 deposit lifts the value past its peak with no gain.
      values = days.zip([ 100.0, 90.0, 190.0, 190.0, 190.0, 190.0, 190.0 ]).to_h
      result = described_class.for(performance(values, { days[2] => 100.0 }))

      expect(result.max_drawdown.depth).to be_within(1e-9).of(-0.1)
      expect(result.max_drawdown.recovery_date).to be_nil
      expect(result.current_drawdown).to be_within(1e-9).of(-0.1)
    end

    it "doesn't read a withdrawal as a drawdown" do
      values = days.zip([ 100.0, 110.0, 55.0, 55.0, 55.0, 55.0, 55.0 ]).to_h
      result = described_class.for(performance(values, { days[2] => -55.0 }))

      expect(result.max_drawdown.depth).to eq(0.0)
    end

    it "starts the index where the portfolio was first funded" do
      values = days.zip([ 0.0, 0.0, 100.0, 90.0, 95.0, 99.0, 99.0 ]).to_h
      result = described_class.for(performance(values, { days[2] => 100.0 }))

      expect(result.max_drawdown.peak_date).to eq(days[2])
      expect(result.max_drawdown.depth).to be_within(1e-9).of(-0.1)
    end
  end
end
