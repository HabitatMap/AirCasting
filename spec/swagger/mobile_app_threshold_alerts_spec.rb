require 'swagger_helper'

# Mobile apps (iOS/Android): legacy threshold (email) alerts. Token auth.
# Deprecated: replaced by /api/v3/{fixed_sessions,stations}/{uuid}/threshold_alerts.
RSpec.describe 'Mobile app — threshold alerts', type: :request do
  # These endpoints accept HTTP Basic only: user token as the username, a
  # literal `X` as the password. The examples sign in through warden, so this
  # header is what the docs show rather than what the test authenticates with.
  let(:Authorization) { "Basic #{Base64.strict_encode64("#{user.authentication_token}:X")}" }

  ALERT_SCHEMA = {
    type: :object,
    required: %w[id session_uuid sensor_name threshold_value frequency timezone_offset],
    properties: {
      id: { type: :integer },
      session_uuid: { type: :string },
      sensor_name: { type: :string, example: 'AirBeam2-PM2.5' },
      threshold_value: { type: :number, format: :float, example: 35.0 },
      frequency: { type: :integer, description: 'Hours between alert emails: at most one email per this many hours. The apps send 1 or 24', example: 1 },
      timezone_offset: { type: :integer, description: 'Seconds offset from UTC', example: -18_000 },
    },
  }.freeze

  path '/api/fixed/threshold_alerts' do
    get 'List the current user\'s threshold alerts' do
      tags 'Mobile app: Threshold alerts [DEPRECATED]'
      deprecated true
      description <<~DESC
        Replaced by `GET /api/v3/fixed_sessions/{uuid}/threshold_alerts` and
        `GET /api/v3/stations/{uuid}/threshold_alerts`; kept for shipped apps.

        Only alerts that fire when a reading goes **above** the value. Alerts that
        fire below a value exist only on `/api/v3` and never appear here, nor can
        `DELETE` below remove them.

        Government station alerts are listed with `session_uuid` = the legacy gov
        session uuid the apps know the station by (the station stream's uuid), not
        the station uuid `/api/v3/stations/{uuid}/threshold_alerts` uses.
      DESC
      security [{ basic_auth: [] }]
      produces 'application/json'

      response '200', 'alerts' do
        schema type: :array, items: ALERT_SCHEMA

        let(:user) { create(:user) }
        let(:session) { create(:fixed_session, user: user, uuid: 'sess-uuid-1') }
        let(:stream) { create(:stream, :fixed, session: session, sensor_name: 'AirBeam2-PM2.5') }
        before do
          create(:threshold_alert, user_id: user.id, stream: stream,
                 session_uuid: 'sess-uuid-1', sensor_name: 'AirBeam2-PM2.5',
                 threshold_value: 35.0, frequency: 1, timezone_offset: -18_000)
          sign_in user
        end
        run_test!
      end
    end

    post 'Create a threshold alert' do
      tags 'Mobile app: Threshold alerts [DEPRECATED]'
      deprecated true
      description <<~DESC
        Replaced by `PUT /api/v3/fixed_sessions/{uuid}/threshold_alerts` and
        `PUT /api/v3/stations/{uuid}/threshold_alerts`; kept for shipped apps.

        Creates an alert that fires **above** the value, on a **fixed** session's
        stream or a government station's. For a government station `session_uuid`
        is the legacy gov session uuid (the station stream's uuid) and
        `sensor_name` is `Government-<type>`; the alert is stored as if made
        through `/api/v3/stations/{uuid}/threshold_alerts`, so both APIs see it.
        A mobile or unknown `session_uuid` answers `400`
        `{"session_uuid": ["fixed session not found"]}`.
      DESC
      security [{ basic_auth: [] }]
      consumes 'application/json'
      produces 'application/json'

      parameter name: :body, in: :body, required: true, schema: {
        type: :object,
        required: %w[data],
        properties: {
          data: {
            type: :object,
            required: %w[sensor_name session_uuid threshold_value frequency timezone_offset],
            properties: {
              sensor_name: { type: :string, example: 'AirBeam2-PM2.5' },
              session_uuid: { type: :string },
              threshold_value: { type: :number, format: :float, example: 35.0 },
              frequency: { type: :integer, description: 'Hours between alert emails (1 or 24)', example: 1 },
              timezone_offset: { type: :integer, example: -18_000 },
            },
          },
        },
      }

      response '201', 'created' do
        schema type: :object, required: %w[id], properties: { id: { type: :integer } }

        let(:user) { create(:user) }
        let(:session) { create(:fixed_session, user: user, uuid: 'sess-uuid-2') }
        let(:stream) { create(:stream, :fixed, session: session, sensor_name: 'AirBeam2-PM2.5') }
        let(:body) do
          { data: { sensor_name: 'AirBeam2-PM2.5', session_uuid: 'sess-uuid-2',
                    threshold_value: 35.0, frequency: 1, timezone_offset: -18_000 } }
        end
        before { stream; sign_in user }
        run_test!
      end

      response '400', 'validation error' do
        schema type: :object, additionalProperties: { type: :array, items: { type: :string } }, example: { field_name: ['error message'] }
        let(:user) { create(:user) }
        let(:body) { { data: { sensor_name: '' } } }
        before { sign_in user }
        run_test!
      end
    end
  end

  path '/api/fixed/threshold_alerts/{id}' do
    delete 'Delete a threshold alert' do
      tags 'Mobile app: Threshold alerts [DEPRECATED]'
      deprecated true
      description <<~DESC
        Replaced by `PUT /api/v3/{fixed_sessions,stations}/{uuid}/threshold_alerts`,
        which deletes whatever the body leaves out; kept for shipped apps. Deletes
        only the caller's `above` alerts, on fixed sessions or government stations;
        any other id answers `401`.
      DESC
      security [{ basic_auth: [] }]
      produces 'application/json'

      parameter name: :id, in: :path, type: :integer, required: true

      response '204', 'deleted' do
        let(:user) { create(:user) }
        let(:session) { create(:fixed_session, user: user, uuid: 'sess-uuid-3') }
        let(:stream) { create(:stream, :fixed, session: session) }
        let(:alert) { create(:threshold_alert, user_id: user.id, stream: stream) }
        let(:id) { alert.id }
        before { sign_in user }
        run_test!
      end

      response '401', 'alert not found for this user' do
        let(:user) { create(:user) }
        let(:id) { 0 }
        before { sign_in user }
        run_test!
      end
    end
  end
end
