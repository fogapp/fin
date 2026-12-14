# typed: strict

module Api
  module Render
    class NetWorth < Api::Render::Base
      extend T::Sig

      # An explicit from/to (any timeframe button) takes precedence over the
      # named range, which older clients still send. An account_group_id
      # narrows it to that group's accounts.
      sig { params(range: NetWorthHistory::RangeKey).returns(T::Hash[Symbol, T.untyped]) }
      def index(range:)
        NetWorthHistory.new(
          range: range, from: date_param(:from), to: date_param(:to), account_ids: account_group_scope
        ).call
      end
    end
  end
end
