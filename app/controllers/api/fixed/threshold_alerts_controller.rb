module Api
  module Fixed
    class ThresholdAlertsController < BaseController
      before_action :authenticate_user_from_token!
      before_action :authenticate_user!
      respond_to :json

      # Legacy endpoints know only 'above' alerts. The shipped apps match an
      # alert to a stream by sensor_name alone, so listing a 'below' row would
      # show it as the stream's 'above' alert, and an edit (delete + create)
      # would delete it. 'below' alerts are managed through
      # /api/v3/fixed_sessions/{uuid}/threshold_alerts only.
      #
      # Government station alerts (/api/v3/stations/{uuid}/threshold_alerts)
      # stay out too: they belong to no session the shipped apps know.
      def index
        alerts = current_user.threshold_alerts.above.on_streams
        array = Api::ToThresholdAlertsArray.new(alerts: alerts).call

        render json: array.to_json, status: :ok
      end

      def create
        contract =
          Api::ThresholdAlertsContract.new.call(params.to_unsafe_hash[:data])
        result =
          Api::CreateThresholdAlert.new(contract: contract, user: current_user)
            .call

        if result.success?
          render json: { id: result.value }, status: :created
        else
          render json: result.errors, status: :bad_request
        end
      end

      def destroy
        ActiveRecord::Base.transaction do
          ::ThresholdAlerts::UserLock.acquire!(current_user)
          current_user.threshold_alerts.above.on_streams.find(params[:id]).destroy!
        end

        head :no_content
      rescue ActiveRecord::RecordNotFound
        head :unauthorized
      rescue ActiveRecord::LockWaitTimeout
        head :service_unavailable
      end

      private

      def alert_params
        data = params[:data]
      end
    end
  end
end
