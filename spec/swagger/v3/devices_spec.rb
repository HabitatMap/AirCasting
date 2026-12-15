require 'swagger_helper'

# The caller's AirBeams, for the app's AirBeam management screen. Behaviour is
# pinned in spec/requests/devices_spec.rb; this file documents the contract.
RSpec.describe 'Devices', type: :request do
  DEVICE_SCHEMA = {
    type: :object,
    required: %w[mac_address model name last_used_at],
    properties: {
      mac_address: { type: :string, example: 'CC8DA2692E7C',
                     description: 'The id the device was registered with by a session create. Addresses the device in PATCH.' },
      model: { type: :string, example: 'AirBeamMini' },
      name: { type: :string, nullable: true, example: 'Backpack',
              description: "The owner's label. A new device is named `<Model>:<mac>`, its streams' " \
                           '`sensor_package_name` (e.g. `AirBeamMini:cc8da2692e7c`). Null only on rows ' \
                           'registered before that default existed and not yet backfilled.' },
      last_used_at: { type: :integer, format: :int64, nullable: true, example: 1_765_360_800_000,
                      description: 'Epoch ms, UTC: time of the newest measurement across the sessions recorded ' \
                                   'with the device. Null for a device with no measurements.' }
    }
  }.freeze

  path '/api/v3/devices' do
    get "[ALPHA] List the caller's AirBeams" do
      tags 'Mobile app: Devices'
      produces 'application/json'
      description <<~DESC
        Every AirBeam the caller owns (`model` starting `AirBeam`), most
        recently used first; those with no measurements come last,
        `last_used_at` null. The phone microphone, which phone-mic sessions also
        register as a device, is not listed. A device is registered by its first
        `POST /api/v3/mobile_sessions` or `POST /api/v3/fixed_sessions` and
        stays listed after its sessions are deleted.
      DESC

      response '200', 'the devices' do
        schema type: :array, items: DEVICE_SCHEMA

        let(:user) { create(:user) }
        let(:Authorization) { "Bearer #{user.authentication_token}" }
        before do
          device = create(:device, user: user, mac_address: 'CC8DA2692E7C', name: 'Backpack')
          create(:mobile_session, user: user, device: device)
        end
        run_test!
      end

      response '401', 'unauthorized' do
        schema type: :object,
               required: %w[error_code message],
               properties: {
                 error_code: { type: :string, example: 'unauthorized' },
                 message: { type: :string, example: 'Unauthorized' }
               }
        let(:Authorization) { 'Bearer invalid' }
        run_test!
      end
    end
  end

  path '/api/v3/devices/{mac_address}' do
    patch '[ALPHA] Rename an AirBeam' do
      tags 'Mobile app: Devices'
      consumes 'application/json'
      produces 'application/json'
      description <<~DESC
        Sets the owner's label for one AirBeam. The only way `name` changes:
        session creates ignore `device.name` and only set the default on a new
        device.

        `mac_address` is matched case-insensitively. Surrounding whitespace in
        `name` is stripped; `null`, `""` or whitespace only resets it to the
        default, `<Model>:<mac>`. Labels need not be unique. Does not change any
        session or stream. The phone microphone answers 404, as it is not
        listed.
      DESC

      parameter name: :mac_address, in: :path, type: :string, required: true,
                example: 'CC8DA2692E7C'
      parameter name: :body, in: :body, required: true, schema: {
        type: :object,
        required: %w[name],
        properties: {
          name: { type: :string, nullable: true, maxLength: 64, example: 'Backpack' }
        }
      }

      response '200', 'the renamed device' do
        schema DEVICE_SCHEMA

        let(:user) { create(:user) }
        let(:Authorization) { "Bearer #{user.authentication_token}" }
        let(:device) { create(:device, user: user, mac_address: 'CC8DA2692E7C') }
        let(:mac_address) { device.mac_address }
        let(:body) { { name: 'Backpack' } }
        before { create(:mobile_session, user: user, device: device) }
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
                     name: [{ code: 'too_long', message: 'size cannot be greater than 64', params: { max: 64 } }]
                   }
                 )
               }

        let(:user) { create(:user) }
        let(:Authorization) { "Bearer #{user.authentication_token}" }
        let(:mac_address) { create(:device, user: user).mac_address }
        let(:body) { { name: 'x' * 65 } }
        run_test!
      end

      response '404', 'no such AirBeam for this user' do
        schema type: :object,
               required: %w[error_code message],
               properties: {
                 error_code: { type: :string, example: 'device_not_found' },
                 message: { type: :string, example: 'Device not found' }
               }
        let(:user) { create(:user) }
        let(:Authorization) { "Bearer #{user.authentication_token}" }
        let(:mac_address) { '000000000000' }
        let(:body) { { name: 'Backpack' } }
        run_test!
      end

      response '401', 'unauthorized' do
        schema type: :object,
               required: %w[error_code message],
               properties: {
                 error_code: { type: :string, example: 'unauthorized' },
                 message: { type: :string, example: 'Unauthorized' }
               }
        let(:Authorization) { 'Bearer invalid' }
        let(:mac_address) { 'CC8DA2692E7C' }
        let(:body) { { name: 'Backpack' } }
        run_test!
      end
    end
  end
end
