# typed: true

module Api
  module V1
    # Account groups: named roll-ups across institutions. The views that take
    # an `account_group_id` (portfolio, performance, sells, dividends, net
    # worth) resolve it through AccountGroups.account_ids.
    class AccountGroupsController < BaseController
      rescue_from AccountGroups::Reorder::Mismatch, with: :render_mismatch

      def index
        render json: renderer.index
      end

      def create
        group = AccountGroups::Save.call(
          AccountGroup.new, name: params.require(:name).to_s, account_ids: account_ids_param || []
        )
        render json: renderer.serialize(group.reload), status: :created
      end

      # A name, a membership list, or both; whichever is omitted stays.
      def update
        group = AccountGroup.find(params[:id])
        AccountGroups::Save.call(group, name: params[:name]&.to_s, account_ids: account_ids_param)
        render json: renderer.serialize(group.reload)
      end

      # Removes the group and its memberships; the accounts are untouched.
      def destroy
        AccountGroup.find(params[:id]).destroy!
        head :no_content
      end

      def reorder
        ids = Array(params.require(:ids)).map(&:to_s)
        AccountGroups::Reorder.call(ids)
        render json: renderer.index
      end

      private

      # Spelled out rather than `renders_with`, whose generated method
      # Sorbet can't see.
      def renderer
        @renderer ||= Api::Render::AccountGroup.new(params: params)
      end

      # nil when the request doesn't mention account_ids (leave membership
      # alone); an explicit empty list clears it. JSON's [] arrives as nil
      # through deep_munge, so key presence is what tells them apart.
      def account_ids_param
        return nil unless params.key?(:account_ids)

        Array(params[:account_ids]).map(&:to_s)
      end

      def render_mismatch(exception)
        render json: { error: exception.message, errors: [ exception.message ] }, status: :unprocessable_content
      end
    end
  end
end
