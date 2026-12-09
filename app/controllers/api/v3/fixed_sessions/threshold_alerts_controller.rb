module Api
  module V3
    module FixedSessions
      # GET/PUT /api/v3/fixed_sessions/{uuid}/threshold_alerts — see
      # Api::V3::ThresholdAlertsActions.
      #
      # Any fixed session the caller could have found works, not only their
      # own: the explore map offers alerts on other people's public monitors,
      # as the legacy endpoint always allowed. A private session of someone
      # else answers 404, the same as one that does not exist.
      #
      # The legacy /api/fixed/threshold_alerts endpoints see only the 'above'
      # half of what this one writes; see Api::Fixed::ThresholdAlertsController.
      class ThresholdAlertsController < BaseController
        include ThresholdAlertsActions

        private

        def load_target
          session = FixedSession
                    .by_uuid(params[:fixed_session_uuid])
                    .where('sessions.user_id = ? OR sessions.contribute', current_user.id)
                    .first
          return @target = ::ThresholdAlerts::Target.fixed_session(session) if session

          render_error(::ThresholdAlerts::ErrorCodes::SESSION_NOT_FOUND, 'Session not found')
        end
      end
    end
  end
end
