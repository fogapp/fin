# typed: strict

module Api
  module Render
    class TransactionLink < Api::Render::Base
      extend T::Sig

      # One transaction's links, oldest first. Another household's
      # transaction is a 404.
      sig { returns(T::Array[T::Hash[Symbol, T.untyped]]) }
      def index
        ::CashTransaction.find(params[:cash_transaction_id]).transaction_links.map { |link| serialize(link) }
      end

      sig { params(link: ::TransactionLink).returns(T::Hash[Symbol, T.untyped]) }
      def serialize(link)
        {
          id:          link.id,
          app:         link.app,
          kind:        link.kind,
          external_id: link.external_id,
          label:       link.label,
          url:         link.url,
          # The app whose token left the link; null when a person did.
          source_app:  link.source_app,
          created_at:  link.created_at
        }
      end
    end
  end
end
