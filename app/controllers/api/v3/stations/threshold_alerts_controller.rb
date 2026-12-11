module Api
  module V3
    module Stations
      # GET/PUT /api/v3/stations/{uuid}/threshold_alerts — alerts on a
      # government station, by `stations.uuid`. Same request and response as
      # the fixed session endpoint; see Api::V3::ThresholdAlertsActions.
      #
      # A station the explore endpoints would not show (excluded, unknown,
      # malformed uuid) answers 404. Streams are named `Government-<type>`, as
      # on /api/v3/explore/stations/{uuid}.
      #
      # `above` alerts also appear on the legacy /api/fixed/threshold_alerts,
      # under the station stream's uuid; see Api::ToThresholdAlertsArray.
      class ThresholdAlertsController < BaseController
        include ThresholdAlertsActions

        private

        def load_target
          streams = ::Explore::StationStreamsQuery.new.government(params[:station_uuid])
          return @target = ::ThresholdAlerts::Target.station(streams, params[:station_uuid]) if streams

          render_error(::ThresholdAlerts::ErrorCodes::STATION_NOT_FOUND, 'Station not found')
        end
      end
    end
  end
end
