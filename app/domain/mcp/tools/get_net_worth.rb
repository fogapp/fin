# typed: false

module Mcp
  module Tools
    class GetNetWorth < Base
      tool_name "get_net_worth"
      description "Current net worth and its history over a named window, " \
                  "broken down by asset class and by account group. Pass an " \
                  "account_group_id (from list_accounts) to narrow it to one group."
      annotations(read_only_hint: true, destructive_hint: false, open_world_hint: false)
      input_schema(
        properties: {
          range: {
            type: "string",
            enum: NetWorthHistory::RangeKey.values.map(&:serialize),
            description: "Chart window (default #{NetWorthHistory::DEFAULT_RANGE.serialize})"
          },
          account_group_id: {
            type: "string",
            description: "Only the accounts in this account group (default: the whole household)"
          }
        },
        required: []
      )

      def self.call(server_context:, range: nil, account_group_id: nil)
        key = NetWorthHistory::RangeKey.try_deserialize(range.to_s)
        account_ids = ::AccountGroups.account_ids(account_group_id)
        # Same computation and payload as GET /net_worth (which renders
        # NetWorthHistory with no explicit from/to), so it shares that
        # endpoint's cache entries. An absent or unrecognized range keys the
        # same as a REST request with no ?range, which also means the default.
        args = key ? { "range" => key.serialize } : {}
        args["account_group_id"] = account_group_id.to_s if account_group_id.present?
        cached_json_response("net_worth", args, params: Api::V1::NetWorthController::NET_WORTH_PARAMS,
                             expires_in: Api::ResponseCache::WARMED_EXPIRES_IN) do
          NetWorthHistory.new(range: key || NetWorthHistory::DEFAULT_RANGE, account_ids: account_ids).call
        end
      rescue ActiveRecord::RecordNotFound
        ::MCP::Tool::Response.new([ { type: "text", text: "No account group #{account_group_id}" } ], error: true)
      end
    end
  end
end
