require 'swagger_helper'

# The caller's threshold alerts on one fixed session, both directions, as one
# document. Replaces /api/fixed/threshold_alerts for apps that know about
# 'below' alerts; the legacy endpoints keep working and see only 'above'.
RSpec.describe 'Fixed Session Threshold Alerts', type: :request do
  # rswag spec constants leak to the top level — keep the names unique.
  THRESHOLD_ALERT_RULE_SCHEMA = {
    type: :object,
    nullable: true,
    required: %w[threshold_value frequency],
    properties: {
      threshold_value: { type: :number, format: :float, example: 35.0 },
      frequency: {
        type: :integer, enum: [1, 24], example: 1,
        description: 'Cooldown in hours: at most one email per this many hours. ' \
                     'Not an averaging window.'
      }
    }
  }.freeze

  THRESHOLD_ALERT_ENTRY_SCHEMA = {
    type: :object,
    required: %w[sensor_name above below],
    properties: {
      sensor_name: { type: :string, example: 'AirBeam3-PM2.5' },
      above: THRESHOLD_ALERT_RULE_SCHEMA.merge(
        description: 'Email when a reading goes above `threshold_value`. `null` = no alert.'
      ),
      below: THRESHOLD_ALERT_RULE_SCHEMA.merge(
        description: 'Email when a reading drops below `threshold_value`. `null` = no alert.'
      )
    }
  }.freeze

  path '/api/v3/fixed_sessions/{uuid}/threshold_alerts' do
    parameter name: :uuid, in: :path, type: :string, required: true

    get "[ALPHA] The caller's threshold alerts on a fixed session" do
      tags 'Mobile app: Thresholds'
      produces 'application/json'
      description <<~DESC
        One entry per stream that has at least one alert, sorted by `sensor_name`.
        Streams with no alert are absent. Only the caller's alerts are returned.

        Any fixed session the caller can see works — their own, or someone
        else's public one. A private session of someone else answers `404`.
      DESC

      response '200', 'the alerts' do
        schema type: :array, items: THRESHOLD_ALERT_ENTRY_SCHEMA

        let(:user) { create(:user) }
        let(:Authorization) { "Bearer #{user.authentication_token}" }
        let(:session_record) { create(:fixed_session, user: user) }
        let(:uuid) { session_record.uuid }
        before do
          stream = create(:stream, :fixed, session: session_record, sensor_name: 'AirBeam3-PM2.5')
          %w[above below].zip([35, 5]).each do |direction, value|
            ThresholdAlert.create!(
              user: user, stream: stream, direction: direction,
              threshold_value: value, frequency: 1,
              session_uuid: session_record.uuid, sensor_name: stream.sensor_name,
              timezone_offset: 0
            )
          end
        end
        run_test!
      end

      response '404', 'session not found, not fixed, or private and not yours' do
        schema type: :object,
               required: %w[error_code message],
               properties: {
                 error_code: { type: :string, example: 'session_not_found' },
                 message: { type: :string, example: 'Session not found' }
               }
        let(:user) { create(:user) }
        let(:Authorization) { "Bearer #{user.authentication_token}" }
        let(:uuid) { 'does-not-exist' }
        run_test!
      end

      response '401', 'unauthorized' do
        schema type: :object,
               required: %w[error_code message],
               properties: {
                 error_code: { type: :string, example: 'unauthorized' },
                 message: { type: :string, example: 'Unauthorized' }
               }
        let(:uuid) { 'any-uuid' }
        let(:Authorization) { 'Bearer invalid' }
        run_test!
      end
    end

    put "[ALPHA] Replace the caller's threshold alerts on a fixed session" do
      tags 'Mobile app: Thresholds'
      consumes 'application/json'
      produces 'application/json'
      description <<~DESC
        **Full replace.** The body is the complete set of the caller's alerts on
        this session. A stream left out of `alerts`, or a direction sent as `null`
        or omitted, loses that alert. `{"alerts": []}` removes them all. Other
        sessions and other users are never touched.

        An alert that already exists is updated in place, so re-saving unchanged
        settings does not reset its cooldown.

        `below.threshold_value` must be less than `above.threshold_value` when both
        are set (`too_large`, with `max`). `sensor_name` must be a stream of this
        session (`not_found`) and appear once (`duplicate`).

        Alerts have no ids here; a stream is addressed by `sensor_name`. The legacy
        `/api/fixed/threshold_alerts` endpoints list and delete only `above` alerts,
        so an app still on them cannot see or remove a `below` alert.

        `503 try_again_later` with `Retry-After` when a concurrent save from the
        same user holds the lock; retry the same body.
      DESC

      parameter name: :body, in: :body, required: true, schema: {
        type: :object,
        required: %w[alerts],
        properties: {
          alerts: {
            type: :array,
            items: {
              type: :object,
              required: %w[sensor_name],
              properties: THRESHOLD_ALERT_ENTRY_SCHEMA[:properties]
            }
          }
        },
        example: {
          alerts: [
            { sensor_name: 'AirBeam3-PM2.5',
              above: { threshold_value: 35, frequency: 1 },
              below: { threshold_value: 5, frequency: 24 } }
          ]
        }
      }

      response '200', 'the alerts as now stored' do
        schema type: :array, items: THRESHOLD_ALERT_ENTRY_SCHEMA

        let(:user) { create(:user) }
        let(:Authorization) { "Bearer #{user.authentication_token}" }
        let(:session_record) { create(:fixed_session, user: user) }
        let(:uuid) { session_record.uuid }
        before { create(:stream, :fixed, session: session_record, sensor_name: 'AirBeam3-PM2.5') }
        let(:body) do
          { alerts: [{ sensor_name: 'AirBeam3-PM2.5',
                       above: { threshold_value: 35, frequency: 1 },
                       below: { threshold_value: 5, frequency: 24 } }] }
        end
        run_test!
      end

      response '400', 'validation error — `fields` names the offending key' do
        schema type: :object,
               required: %w[error_code message],
               properties: {
                 error_code: { type: :string, example: 'validation_error' },
                 message: { type: :string, example: 'Request body is invalid' },
                 fields: ERROR_FIELDS_SCHEMA.merge(
                   example: {
                     alerts: {
                       '0' => {
                         below: {
                           threshold_value: [
                             { code: 'too_large',
                               message: 'must be lower than above.threshold_value',
                               params: { max: 10.0 } }
                           ]
                         }
                       }
                     }
                   }
                 )
               }

        let(:user) { create(:user) }
        let(:Authorization) { "Bearer #{user.authentication_token}" }
        let(:session_record) { create(:fixed_session, user: user) }
        let(:uuid) { session_record.uuid }
        before { create(:stream, :fixed, session: session_record, sensor_name: 'AirBeam3-PM2.5') }
        let(:body) do
          { alerts: [{ sensor_name: 'AirBeam3-PM2.5',
                       above: { threshold_value: 10, frequency: 1 },
                       below: { threshold_value: 10, frequency: 1 } }] }
        end
        run_test!
      end

      response '404', 'session not found, not fixed, or private and not yours' do
        schema type: :object,
               required: %w[error_code message],
               properties: {
                 error_code: { type: :string, example: 'session_not_found' },
                 message: { type: :string, example: 'Session not found' }
               }
        let(:user) { create(:user) }
        let(:Authorization) { "Bearer #{user.authentication_token}" }
        let(:uuid) { 'does-not-exist' }
        let(:body) { { alerts: [] } }
        run_test!
      end

      response '401', 'unauthorized' do
        schema type: :object,
               required: %w[error_code message],
               properties: {
                 error_code: { type: :string, example: 'unauthorized' },
                 message: { type: :string, example: 'Unauthorized' }
               }
        let(:uuid) { 'any-uuid' }
        let(:Authorization) { 'Bearer invalid' }
        let(:body) { { alerts: [] } }
        run_test!
      end
    end
  end
end
