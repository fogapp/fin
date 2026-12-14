# typed: true

module Api
  module V1
    class NetWorthController < BaseController
      # The params GET /net_worth reads, shared with the get_net_worth MCP
      # tool so the two key the same cache entries.
      NET_WORTH_PARAMS = %i[range from to account_group_id].freeze

      def index
        range = enum_param(NetWorthHistory::RangeKey, :range, default: NetWorthHistory::DEFAULT_RANGE)
        render_cached("net_worth", params: NET_WORTH_PARAMS, expires_in: Api::ResponseCache::WARMED_EXPIRES_IN) do
          Api::Render::NetWorth.new(params: params).index(range: T.must(range))
        end
      end
    end
  end
end
