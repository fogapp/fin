# typed: strict

module Api
  module Render
    class AccountGroup < Api::Render::Base
      extend T::Sig

      sig { returns(T::Array[T::Hash[Symbol, T.untyped]]) }
      def index
        ::AccountGroup.ordered.includes(:account_group_memberships).map { |g| serialize(g) }
      end

      sig { params(group: ::AccountGroup).returns(T::Hash[Symbol, T.untyped]) }
      def serialize(group)
        {
          id:          group.id,
          name:        group.name,
          position:    group.position,
          account_ids: group.account_group_memberships.map(&:account_id).sort
        }
      end
    end
  end
end
