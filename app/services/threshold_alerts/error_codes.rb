module ThresholdAlerts
  # Codes the v3 threshold-alert endpoints add on top of `Api::ErrorCodes`.
  # Spelled like the session endpoints' own, so a client handles
  # `session_not_found` the same way wherever it meets it.
  module ErrorCodes
    SESSION_NOT_FOUND = 'session_not_found'
    STATION_NOT_FOUND = 'station_not_found'
    TRY_AGAIN_LATER   = 'try_again_later'
  end
end
