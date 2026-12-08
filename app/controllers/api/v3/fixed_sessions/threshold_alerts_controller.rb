module Api
  module V3
    module FixedSessions
      # The caller's threshold alerts on one fixed session, both directions, as
      # one document: GET reads it, PUT replaces it. A stream left out of the
      # PUT body loses its alerts — the body is the complete set.
      #
      # Any fixed session the caller could have found works, not only their
      # own: the explore map offers alerts on other people's public monitors,
      # as the legacy endpoint always allowed. A private session of someone
      # else answers 404, the same as one that does not exist.
      #
      # The legacy /api/fixed/threshold_alerts endpoints see only the 'above'
      # half of what this one writes; see Api::Fixed::ThresholdAlertsController.
      class ThresholdAlertsController < BaseController
        before_action :authenticate_user_from_bearer_token
        before_action :require_authentication!
        before_action :load_session

        def show
          alerts = current_user
                   .threshold_alerts
                   .where(stream_id: @session.streams.select(:id))
                   .includes(:stream)

          render json: serializer.call(alerts), status: :ok
        end

        def update
          contract = Api::ReplaceThresholdAlertsContract.new(session: @session).call(payload)
          return render_validation_error(contract.errors) if contract.failure?

          result = ::ThresholdAlerts::Replacer.new.call(
            user: current_user,
            session: @session,
            alerts: contract.to_h[:alerts],
          )
          return render_failure(result) unless result.success?

          render json: serializer.call(result.value[:alerts]), status: :ok
        end

        private

        # Route and wrapper params are stripped by the contract.
        def payload
          params.to_unsafe_h.deep_symbolize_keys
        end

        def load_session
          @session = FixedSession
                     .by_uuid(params[:fixed_session_uuid])
                     .where('sessions.user_id = ? OR sessions.contribute', current_user.id)
                     .first
          return if @session

          render_error(::ThresholdAlerts::ErrorCodes::SESSION_NOT_FOUND, 'Session not found')
        end

        def serializer
          @serializer ||= ::ThresholdAlerts::Serializer.new
        end
      end
    end
  end
end
