# typed: true

module Api
  module V1
    # The household's target asset mix, its drift, and a tax-aware rebalance
    # suggestion. Advice only: nothing here trades.
    class AllocationsController < BaseController
      # GET /api/v1/allocation
      def show
        render json: Api::Render::Allocation.new.index
      end

      # PUT /api/v1/allocation/targets — replaces the whole mix.
      #   { targets: [{ asset_class: "Equity", target_pct: 60 }, ...], drift_band_pct: 5 }
      def update
        target = AllocationTarget.first || AllocationTarget.new
        target.targets = targets_param
        target.drift_band_pct = params[:drift_band_pct] if params.key?(:drift_band_pct)
        # A new mix starts the alert bookkeeping over.
        target.alerted_classes = []
        target.save!
        render json: Api::Render::Allocation.new.index(target: target)
      end

      # DELETE /api/v1/allocation/targets
      def destroy
        AllocationTarget.first&.destroy!
        render json: Api::Render::Allocation.new.index(target: nil)
      end

      # GET /api/v1/allocation/plan?new_cash=10000
      def plan
        render json: Api::Render::Allocation.new(params: params).plan
      end

      private

      def targets_param
        raw = params.require(:targets)
        raise ActionController::BadRequest, "targets must be a list" unless raw.is_a?(Array)

        raw.each_with_object({}) do |entry, out|
          entry = entry.permit(:asset_class, :target_pct)
          out[entry[:asset_class].to_s] = entry[:target_pct]
        end
      end
    end
  end
end
