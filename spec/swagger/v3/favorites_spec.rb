require 'swagger_helper'

RSpec.describe 'Favorites', type: :request do
  error_schema = lambda do |code, message|
    {
      type: :object,
      required: %w[error_code message],
      properties: {
        error_code: { type: :string, example: code },
        message: { type: :string, example: message },
      },
    }
  end

  stream_schema = {
    type: :object,
    required: %w[stream_id sensor_name measurement_type unit_symbol last_measurement average_value],
    properties: {
      stream_id: {
        type: :integer, example: 35_404,
        description: '`streams.id` for AirBeam, `station_streams.id` for government — unique only ' \
                     'within a `source`. The same id the explore endpoints send',
      },
      sensor_name: {
        type: :string, example: 'AirBeamMini-PM1',
        description: 'As on `/api/v3/explore/stations/{uuid}`: `Government-<pollutant>` for a ' \
                     'government stream',
      },
      measurement_type: { type: :string, example: 'Particulate Matter' },
      unit_symbol: { type: :string, example: 'µg/m³' },
      last_measurement: {
        type: :object, nullable: true,
        required: %w[value time],
        description: 'The value the explore station detail shows as NOW, same shape. **Always null ' \
                     'for a mobile session** (read `average_value`), and null for a stream that has ' \
                     'never reported',
        properties: {
          value: {
            type: :integer, example: 8,
            description: 'Rounded to a whole number. AirBeam fixed: the last hourly average, or ' \
                         'the newest reading while there is none. Government: the newest reading',
          },
          time: { type: :integer, format: :int64, example: 1_793_282_400_000,
                  description: 'Epoch milliseconds, UTC' },
        },
      },
      average_value: {
        type: :integer, nullable: true, example: nil,
        description: 'Mobile sessions only: the session average of this stream, rounded. **Always ' \
                     'null for a fixed session and a government station**',
      },
    },
  }

  item_schema = {
    type: :object,
    required: %w[uuid source session_type title provider latitude longitude time_zone device_model
                 is_indoor tag_list is_active is_available streams],
    properties: {
      uuid: {
        type: :string, example: '0b7e3f5a-6c1d-4e2f-9a8b-3c4d5e6f7a8b',
        description: '`sessions.uuid` for AirBeam, `stations.uuid` for government — what PUT and ' \
                     'DELETE take',
      },
      source: { type: :string, enum: %w[airbeam government], example: 'airbeam' },
      session_type: {
        type: :string, enum: %w[fixed mobile], example: 'fixed',
        description: '`mobile` only for an AirBeam mobile session (always the caller\'s own). ' \
                     'Government stations are `fixed`',
      },
      title: { type: :string, example: 'Home AirBeam Garden' },
      provider: {
        type: :string, example: 'jane',
        description: "AirBeam: the owner's username. Government: the source's full name",
      },
      latitude: {
        type: :number, format: :double, nullable: true, example: 40.1,
        description: 'For a mobile session, where it started',
      },
      longitude: { type: :number, format: :double, nullable: true, example: -73.2 },
      time_zone: {
        type: :string, example: 'America/New_York',
        description: 'IANA zone of the sensor; render `last_measurement.time` in it',
      },
      device_model: {
        type: :string, nullable: true, example: 'AirBeamMini',
        description: 'Model only, as on the explore station detail. Null for government, for a ' \
                     'phone-microphone session, and where no known model can be read',
      },
      is_indoor: { type: :boolean, example: false, description: 'Always false for government' },
      tag_list: {
        type: :string, example: 'home alaska',
        description: 'Space-separated, as on `/api/v3/fixed_sessions`. Empty for government',
      },
      is_active: {
        type: :boolean, example: true,
        description: 'Not finished by its owner and reported within the last 24 hours. A mobile ' \
                     'session reports through its end time',
      },
      is_available: {
        type: :boolean, example: true,
        description: 'Whether it could be added today, which is also whether "See details" ' \
                     '(`/api/v3/explore/stations/{uuid}`) opens. False for a government station ' \
                     'excluded from the map since it was added — still listed, with its readings — ' \
                     'and for someone else\'s session the map no longer shows, listed with no ' \
                     'streams. Show it greyed out and offer removal, not details',
      },
      streams: {
        type: :array,
        description: 'Every stream, catalogue order first, the rest by sensor name. Each carries ' \
                     'its value, so switching streams on a card needs no request. Empty for an ' \
                     'own session that has no streams yet, and for someone else\'s unavailable session',
        items: stream_schema,
      },
    },
  }

  list_schema = {
    type: :object,
    required: %w[favorites],
    properties: {
      favorites: {
        type: :array,
        description: 'In the caller\'s order, top first. No position numbers: the array order is ' \
                     'the order',
        items: item_schema,
      },
    },
  }

  let(:user) { create(:user) }
  let(:Authorization) { "Bearer #{user.authentication_token}" }
  let(:measured_at) { 1.hour.ago.change(usec: 0) }

  let(:fixed) do
    create(:fixed_session, user: create(:user), title: 'Home AirBeam Garden',
                           last_measurement_at: 5.minutes.ago).tap do |session|
      stream = create(:stream, session: session, sensor_name: 'AirBeamMini-PM1',
                               measurement_type: 'Particulate Matter', unit_symbol: 'µg/m³',
                               sensor_package_name: 'AirBeamMini:00189610719f')
      create(:fixed_measurement, stream: stream, value: 8.4, time: measured_at,
                                 time_with_time_zone: measured_at)
    end
  end

  let(:mobile) do
    create(:mobile_session, user: user, title: 'Commute').tap do |session|
      create(:stream, session: session, sensor_name: 'AirBeam3-PM2.5',
                      measurement_type: 'Particulate Matter', unit_symbol: 'µg/m³',
                      average_value: 13.6)
    end
  end

  path '/api/v3/favorites' do
    get "[ALPHA] The caller's favourites" do
      tags 'Mobile app: Favorites'
      produces 'application/json'
      description <<~DESC
        Everything a favourites card shows, for every favourite at once, in the caller's order.
        Field for field a subset of `GET /api/v3/explore/stations/{uuid}` (same names, types and
        rounding) minus `share_url`, `update_frequency` and `last_24h`, plus `session_type`,
        `is_indoor`, `tag_list`, `is_available` and per stream `average_value`.

        Not paginated.

        **Every favourite is listed**, including one the caller could no longer add — a
        government station excluded from the map since — with `is_available: false`, so it can
        be shown greyed out and removed.
      DESC

      response '200', 'the favourites, top first' do
        schema list_schema

        before do
          Favorite.create!(user: user, session: fixed, position: 1)
          Favorite.create!(user: user, session: mobile, position: 2)
        end

        run_test! do |response|
          favorites = JSON.parse(response.body)['favorites']

          expect(favorites.map { |f| [f['uuid'], f['session_type']] })
            .to eq([[mobile.uuid, 'mobile'], [fixed.uuid, 'fixed']])
          expect(favorites.first['streams'].sole)
            .to include('last_measurement' => nil, 'average_value' => 14)
          expect(favorites.last['streams'].sole).to include(
            'last_measurement' => { 'value' => 8, 'time' => measured_at.to_i * 1_000 },
            'average_value' => nil,
          )
        end
      end

      response '401', 'no or invalid token' do
        schema error_schema.call('unauthorized', 'Unauthorized')
        let(:Authorization) { 'Bearer invalid' }
        run_test!
      end
    end
  end

  path '/api/v3/favorites/{uuid}' do
    parameter name: :uuid, in: :path, required: true, schema: { type: :string },
              description: 'A session `uuid` (from the explore endpoints or the caller\'s own ' \
                           'session lists) or a government station `uuid`'

    put '[ALPHA] Add a favourite' do
      tags 'Mobile app: Favorites'
      produces 'application/json'
      description <<~DESC
        Adds it **on top** of the list and answers it as `GET /api/v3/favorites` lists it.

        What can be a favourite: any AirBeam fixed session of the caller's, someone else's
        AirBeam fixed session the explore map would show (contributed, outdoor), any AirBeam
        mobile session of the caller's, and a government station the explore map shows.
        Anything else answers 404, the same as a uuid that does not exist.

        **Idempotent:** adding an existing favourite answers 200 and leaves it where it is in the
        order — this is not "move to top"; use `PUT /api/v3/favorites/order` for that.
      DESC

      response '200', 'the favourite, as the list shows it' do
        schema item_schema
        let(:uuid) { fixed.uuid }

        run_test! do |response|
          expect(JSON.parse(response.body)).to include('uuid' => fixed.uuid, 'source' => 'airbeam')
          expect(user.favorites.pluck(:session_id)).to eq([fixed.id])
        end
      end

      response '404', 'nothing the caller may favourite has this uuid' do
        schema error_schema.call('not_found', 'Session or station not found')
        let(:uuid) { create(:mobile_session, user: create(:user)).uuid }

        run_test! do
          expect(user.favorites).to be_empty
        end
      end

      response '401', 'no or invalid token' do
        schema error_schema.call('unauthorized', 'Unauthorized')
        let(:Authorization) { 'Bearer invalid' }
        let(:uuid) { fixed.uuid }
        run_test!
      end
    end

    delete '[ALPHA] Remove a favourite' do
      tags 'Mobile app: Favorites'
      description <<~DESC
        **Idempotent:** 204 whether or not it was a favourite. The rest keep their order.
      DESC

      response '204', 'not a favourite any more' do
        let(:uuid) { fixed.uuid }
        before { Favorite.create!(user: user, session: fixed, position: 1) }

        run_test! do
          expect(user.favorites).to be_empty
        end
      end

      response '401', 'no or invalid token' do
        schema error_schema.call('unauthorized', 'Unauthorized')
        let(:Authorization) { 'Bearer invalid' }
        let(:uuid) { fixed.uuid }
        run_test!
      end
    end
  end

  path '/api/v3/favorites/order' do
    put '[ALPHA] Reorder the favourites' do
      tags 'Mobile app: Favorites'
      consumes 'application/json'
      produces 'application/json'
      description <<~DESC
        The caller's favourites by `uuid`, **top first** — the whole list as it stands when a
        drag ends. Answers the list in its new order, as `GET /api/v3/favorites` would.

        Lenient about the set, since another device may have changed it since this one loaded:
        a `uuid` that is not a favourite is ignored, and a favourite left out keeps its relative
        order **below** the listed ones.
      DESC

      parameter name: :body, in: :body, required: true, schema: {
        type: :object,
        required: %w[uuids],
        properties: {
          uuids: { type: :array, items: { type: :string } },
        },
        example: { uuids: %w[0b7e3f5a-6c1d-4e2f-9a8b-3c4d5e6f7a8b fixed-uuid-1] },
      }

      response '200', 'the favourites in their new order' do
        schema list_schema
        let(:body) { { uuids: [fixed.uuid, mobile.uuid] } }

        before do
          Favorite.create!(user: user, session: fixed, position: 1)
          Favorite.create!(user: user, session: mobile, position: 2)
        end

        run_test! do |response|
          expect(JSON.parse(response.body)['favorites'].map { |f| f['uuid'] })
            .to eq([fixed.uuid, mobile.uuid])
        end
      end

      response '400', 'validation error — `fields` names the offending entry' do
        schema type: :object,
               required: %w[error_code message fields],
               properties: {
                 error_code: { type: :string, example: 'validation_error' },
                 message: { type: :string, example: 'Request body is invalid' },
                 fields: ERROR_FIELDS_SCHEMA.merge(
                   example: {
                     uuids: {
                       '1' => [
                         { code: 'duplicate', message: 'duplicates the entry at index 0',
                           params: { index: 0 } },
                       ],
                     },
                   },
                 ),
               }
        let(:body) { { uuids: [fixed.uuid, fixed.uuid.upcase] } }

        run_test! do |response|
          expect(JSON.parse(response.body).dig('fields', 'uuids', '1', 0, 'code')).to eq('duplicate')
        end
      end

      response '401', 'no or invalid token' do
        schema error_schema.call('unauthorized', 'Unauthorized')
        let(:Authorization) { 'Bearer invalid' }
        let(:body) { { uuids: [] } }
        run_test!
      end
    end
  end
end
