require 'swagger_helper'

# The caller's threshold alerts on one government station. Same request and
# response as /api/v3/fixed_sessions/{uuid}/threshold_alerts; the schemas live in
# swagger_helper.rb.
RSpec.describe 'Station Threshold Alerts', type: :request do
  let(:source) { create(:source) }
  let(:station_record) { create(:station, source: source, uuid: SecureRandom.uuid) }
  let(:config) { create(:stream_configuration, measurement_type: 'PM2.5', unit_symbol: 'µg/m³') }
  before do
    create(:station_stream, source: source, station: station_record,
                            stream_configuration: config, uuid: SecureRandom.uuid)
  end

  path '/api/v3/stations/{uuid}/threshold_alerts' do
    parameter name: :uuid, in: :path, type: :string, required: true,
              description: "The station's `uuid`, as `/api/v3/explore/map` and " \
                           '`/api/v3/explore/stations/{uuid}` give it'

    get "[ALPHA] The caller's threshold alerts on a government station" do
      tags 'Mobile app: Threshold alerts'
      produces 'application/json'
      description <<~DESC
        Same response as `GET /api/v3/fixed_sessions/{uuid}/threshold_alerts`, on a
        government station. Streams are named as on `/api/v3/explore/stations/{uuid}`:
        `Government-PM2.5`, `Government-NO2`, `Government-Ozone`.

        `above` alerts also appear on the legacy `/api/fixed/threshold_alerts`,
        under the station stream's uuid (the legacy gov session uuid shipped apps
        know the station by).
      DESC

      response '200', 'the alerts' do
        schema type: :array, items: THRESHOLD_ALERT_ENTRY_SCHEMA

        let(:user) { create(:user) }
        let(:Authorization) { "Bearer #{user.authentication_token}" }
        let(:uuid) { station_record.uuid }
        run_test!
      end

      response '404', 'station not found or not shown on the map' do
        schema type: :object,
               required: %w[error_code message],
               properties: {
                 error_code: { type: :string, example: 'station_not_found' },
                 message: { type: :string, example: 'Station not found' }
               }
        let(:user) { create(:user) }
        let(:Authorization) { "Bearer #{user.authentication_token}" }
        let(:uuid) { SecureRandom.uuid }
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

    put "[ALPHA] Replace the caller's threshold alerts on a government station" do
      tags 'Mobile app: Threshold alerts'
      consumes 'application/json'
      produces 'application/json'
      description <<~DESC
        **Full replace**, exactly as `PUT /api/v3/fixed_sessions/{uuid}/threshold_alerts`:
        the body is the complete set of the caller's alerts on this station; a stream or
        direction left out is deleted; `{"alerts": []}` removes them all. Same validation
        codes. `sensor_name` is one of the station's `Government-<type>` streams
        (`not_found` otherwise).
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
            { sensor_name: 'Government-PM2.5',
              above: { threshold_value: 35, frequency: 1 },
              below: { threshold_value: 5, frequency: 24 } }
          ]
        }
      }

      response '200', 'the alerts as now stored' do
        schema type: :array, items: THRESHOLD_ALERT_ENTRY_SCHEMA

        let(:user) { create(:user) }
        let(:Authorization) { "Bearer #{user.authentication_token}" }
        let(:uuid) { station_record.uuid }
        let(:body) do
          { alerts: [{ sensor_name: 'Government-PM2.5',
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
                         sensor_name: [
                           { code: 'not_found',
                             message: "this station has no 'Government-NO2' stream",
                             params: { sensor_name: 'Government-NO2' } }
                         ]
                       }
                     }
                   }
                 )
               }

        let(:user) { create(:user) }
        let(:Authorization) { "Bearer #{user.authentication_token}" }
        let(:uuid) { station_record.uuid }
        let(:body) do
          { alerts: [{ sensor_name: 'Government-NO2', above: { threshold_value: 50, frequency: 1 } }] }
        end
        run_test!
      end

      response '404', 'station not found or not shown on the map' do
        schema type: :object,
               required: %w[error_code message],
               properties: {
                 error_code: { type: :string, example: 'station_not_found' },
                 message: { type: :string, example: 'Station not found' }
               }
        let(:user) { create(:user) }
        let(:Authorization) { "Bearer #{user.authentication_token}" }
        let(:uuid) { SecureRandom.uuid }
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
