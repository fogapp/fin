# typed: true

module Api
  module V1
    # Fees the household paid, from both ledgers (Fees::Report). Without a
    # `from` (the page's "All" timeframe) the window starts at the earliest
    # transaction in either ledger, capped at ten years.
    class FeesController < BaseController
      MAX_WINDOW = 10.years

      def index
        to   = date_param(:to) || Date.current
        from = date_param(:from) || earliest_activity || (to << 12).next_day
        from = [ from, to - MAX_WINDOW ].max

        render_cached("fees", params: %i[from to]) do
          Fees::Report.call(from: from, to: to)
        end
      end

      private

      def earliest_activity
        [ CashTransaction.minimum(:transaction_date), InvestmentTransaction.minimum(:trade_date) ].compact.min
      end

      def date_param(key)
        Date.iso8601(params[key]) if params[key].present?
      rescue Date::Error
        nil
      end
    end
  end
end
