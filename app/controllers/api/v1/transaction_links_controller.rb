# typed: true

module Api
  module V1
    # A cash transaction's links to its paperwork in other apps
    # (TransactionLink): /api/v1/cash_transactions/:cash_transaction_id/links.
    #
    # This is the one place a filing-scoped token may write
    # (ApiTokenAuthentication#filing_request?). Such a token acts as its
    # app: the links it creates carry the app's name as source_app whatever
    # the request says, and it may delete only links that carry it.
    class TransactionLinksController < BaseController
      renders_with Api::Render::TransactionLink

      rescue_from TransactionLinks::Add::KeyTaken, with: :render_key_taken

      def index
        render json: renderer.index
      end

      # 201 with the new link; 200 with the existing one when this token's
      # app already made a link under the same source_key.
      def create
        result = TransactionLinks::Add.call(
          transaction, link_params, source_app: Current.api_token.app, by: Current.user
        )
        render json: renderer.serialize(result.link), status: result.created ? :created : :ok
      end

      def destroy
        link = transaction.transaction_links.find(params[:id])
        return render_not_its_link unless Current.api_token.may_remove_link?(link)

        TransactionLinks::Remove.call(link, source_app: Current.api_token.app, by: Current.user)
        head :no_content
      end

      private

      # Creating and deleting links is what a filing token is for.
      def filing_request?
        true
      end

      def transaction
        @transaction ||= CashTransaction.find(params[:cash_transaction_id])
      end

      # source_app is deliberately not accepted: it is the token's app.
      def link_params
        params.require(:link).permit(*TransactionLinks::Add::ATTRIBUTES)
      end

      def render_not_its_link
        message = "This token can only remove the links #{Current.api_token.app} added."
        render json: { error: message, errors: [ message ] }, status: :forbidden
      end

      def render_key_taken(exception)
        render json: { error: exception.message }, status: :conflict
      end
    end
  end
end
