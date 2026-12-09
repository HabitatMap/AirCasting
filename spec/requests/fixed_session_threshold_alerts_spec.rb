require 'rails_helper'

# GET/PUT /api/v3/fixed_sessions/{uuid}/threshold_alerts — the caller's alerts
# on one session, both directions, replaced as a whole.
#
# The legacy /api/fixed/threshold_alerts endpoints must keep seeing only the
# 'above' half: the shipped apps match an alert to a stream by sensor_name
# alone, so a 'below' row there would be shown as the 'above' alert and could
# be deleted by an edit.
describe 'Threshold alerts on a fixed session' do
  let(:user) { create(:user) }
  let(:session_record) { create(:fixed_session, user: user) }
  let!(:pm25) { create(:stream, :fixed, session: session_record, sensor_name: 'AirBeam3-PM2.5') }
  let!(:pm10) { create(:stream, :fixed, session: session_record, sensor_name: 'AirBeam3-PM10') }

  def headers(token: user.authentication_token)
    {
      'CONTENT_TYPE' => 'application/json',
      'ACCEPT' => 'application/json',
      'Authorization' => "Bearer #{token}",
    }
  end

  def alerts_path(uuid = session_record.uuid)
    "/api/v3/fixed_sessions/#{uuid}/threshold_alerts"
  end

  def put_alerts(alerts, uuid: session_record.uuid)
    put alerts_path(uuid), params: { alerts: alerts }.to_json, headers: headers
  end

  def create_alert!(stream:, direction:, threshold_value:, frequency: 1, owner: user, **rest)
    ThresholdAlert.create!(
      user: owner,
      stream: stream,
      direction: direction,
      threshold_value: threshold_value,
      frequency: frequency,
      session_uuid: stream.session.uuid,
      sensor_name: stream.sensor_name,
      timezone_offset: 0,
      **rest,
    )
  end

  describe 'GET' do
    it 'groups both directions per stream, sorted by sensor name' do
      create_alert!(stream: pm25, direction: 'above', threshold_value: 35, frequency: 1)
      create_alert!(stream: pm25, direction: 'below', threshold_value: 5, frequency: 24)
      create_alert!(stream: pm10, direction: 'above', threshold_value: 50)

      get alerts_path, headers: headers

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq(
        [
          { 'sensor_name' => 'AirBeam3-PM10',
            'above' => { 'threshold_value' => 50.0, 'frequency' => 1 },
            'below' => nil },
          { 'sensor_name' => 'AirBeam3-PM2.5',
            'above' => { 'threshold_value' => 35.0, 'frequency' => 1 },
            'below' => { 'threshold_value' => 5.0, 'frequency' => 24 } },
        ],
      )
    end

    it "leaves out other users' alerts on the same session" do
      create_alert!(stream: pm25, direction: 'above', threshold_value: 35, owner: create(:user))

      get alerts_path, headers: headers

      expect(response.parsed_body).to eq([])
    end

    it "works on someone else's public session" do
      public_session = create(:fixed_session, user: create(:user), contribute: true)

      get alerts_path(public_session.uuid), headers: headers

      expect(response).to have_http_status(:ok)
    end

    it "answers 404 for someone else's private session" do
      private_session = create(:fixed_session, user: create(:user), contribute: false)

      get alerts_path(private_session.uuid), headers: headers

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body['error_code']).to eq('session_not_found')
    end

    it 'answers 404 for a mobile session' do
      mobile = create(:mobile_session, user: user)

      get alerts_path(mobile.uuid), headers: headers

      expect(response).to have_http_status(:not_found)
    end

    it 'answers 401 without a valid token' do
      get alerts_path, headers: headers(token: 'nope')

      expect(response).to have_http_status(:unauthorized)
      expect(response.parsed_body['error_code']).to eq('unauthorized')
    end

    # Write paths keep sensor names unique per session, but the legacy
    # find-or-create has no unique index behind it (a race can duplicate a name)
    # and old data predates the checks. Alerts on every stream stay visible.
    it 'lists alerts on both streams of a duplicated sensor name' do
      twin = create(:stream, :fixed, session: session_record, sensor_name: 'AirBeam3-PM2.5')
      create_alert!(stream: pm25, direction: 'above', threshold_value: 35)
      create_alert!(stream: twin, direction: 'below', threshold_value: 5)

      get alerts_path, headers: headers

      expect(response.parsed_body).to eq(
        [{ 'sensor_name' => 'AirBeam3-PM2.5',
           'above' => { 'threshold_value' => 35.0, 'frequency' => 1 },
           'below' => { 'threshold_value' => 5.0, 'frequency' => 1 } }],
      )
    end
  end

  describe 'PUT' do
    it 'creates both directions and answers the new set' do
      put_alerts(
        [{ sensor_name: 'AirBeam3-PM2.5',
           above: { threshold_value: 35, frequency: 1 },
           below: { threshold_value: 5, frequency: 24 } }],
      )

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq(
        [{ 'sensor_name' => 'AirBeam3-PM2.5',
           'above' => { 'threshold_value' => 35.0, 'frequency' => 1 },
           'below' => { 'threshold_value' => 5.0, 'frequency' => 24 } }],
      )
      expect(ThresholdAlert.where(stream: pm25).pluck(:direction)).to contain_exactly('above', 'below')
      expect(ThresholdAlert.where(stream: pm25).pluck(:session_uuid, :sensor_name).uniq)
        .to eq([[session_record.uuid, 'AirBeam3-PM2.5']])
    end

    # Re-saving unchanged settings must not reset the cooldown or the
    # worker's search window.
    it 'updates an existing alert in place, keeping its id and timestamps' do
      emailed_at = 2.hours.ago.change(usec: 0)
      alert = create_alert!(stream: pm25, direction: 'above', threshold_value: 35,
                            last_email_at: emailed_at, last_check_at: emailed_at)

      put_alerts([{ sensor_name: 'AirBeam3-PM2.5', above: { threshold_value: 40, frequency: 24 } }])

      expect(response).to have_http_status(:ok)
      alert.reload
      expect(alert.threshold_value).to eq(40)
      expect(alert.frequency).to eq(24)
      expect(alert.last_email_at).to eq(emailed_at)
      expect(ThresholdAlert.count).to eq(1)
    end

    it 'deletes the alerts of a stream left out of the body' do
      create_alert!(stream: pm10, direction: 'above', threshold_value: 50)
      create_alert!(stream: pm10, direction: 'below', threshold_value: 2)

      put_alerts([{ sensor_name: 'AirBeam3-PM2.5', above: { threshold_value: 35, frequency: 1 } }])

      expect(ThresholdAlert.where(stream: pm10)).to be_empty
      expect(ThresholdAlert.where(stream: pm25).count).to eq(1)
    end

    it 'deletes one direction sent as null' do
      create_alert!(stream: pm25, direction: 'above', threshold_value: 35)
      create_alert!(stream: pm25, direction: 'below', threshold_value: 5)

      put_alerts([{ sensor_name: 'AirBeam3-PM2.5', above: { threshold_value: 35, frequency: 1 }, below: nil }])

      expect(ThresholdAlert.where(stream: pm25).pluck(:direction)).to eq(['above'])
    end

    it 'deletes one direction whose key is left out' do
      create_alert!(stream: pm25, direction: 'above', threshold_value: 35)
      create_alert!(stream: pm25, direction: 'below', threshold_value: 5)

      put_alerts([{ sensor_name: 'AirBeam3-PM2.5', below: { threshold_value: 5, frequency: 1 } }])

      expect(response).to have_http_status(:ok)
      expect(ThresholdAlert.where(stream: pm25).pluck(:direction)).to eq(['below'])
    end

    it 'clears a stream sent with neither direction, like one left out' do
      create_alert!(stream: pm25, direction: 'above', threshold_value: 35)
      create_alert!(stream: pm10, direction: 'above', threshold_value: 50)

      put_alerts(
        [{ sensor_name: 'AirBeam3-PM2.5' },
         { sensor_name: 'AirBeam3-PM10', above: { threshold_value: 50, frequency: 1 } }],
      )

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.map { |entry| entry['sensor_name'] }).to eq(['AirBeam3-PM10'])
      expect(ThresholdAlert.where(stream: pm25)).to be_empty
    end

    it 'creates only a below alert when only below is sent' do
      put_alerts([{ sensor_name: 'AirBeam3-PM2.5', below: { threshold_value: 5, frequency: 24 } }])

      expect(response.parsed_body).to eq(
        [{ 'sensor_name' => 'AirBeam3-PM2.5',
           'above' => nil,
           'below' => { 'threshold_value' => 5.0, 'frequency' => 24 } }],
      )
      expect(ThresholdAlert.where(stream: pm25).pluck(:direction)).to eq(['below'])
    end

    it 'clears every alert on the session for an empty list' do
      create_alert!(stream: pm25, direction: 'above', threshold_value: 35)

      put_alerts([])

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq([])
      expect(ThresholdAlert.count).to eq(0)
    end

    it "does not touch the caller's alerts on other sessions, or other users' alerts" do
      other_stream = create(:stream, :fixed, session: create(:fixed_session, user: user), sensor_name: 'AirBeam3-PM2.5')
      mine_elsewhere = create_alert!(stream: other_stream, direction: 'above', threshold_value: 1)
      theirs_here = create_alert!(stream: pm25, direction: 'above', threshold_value: 1, owner: create(:user))

      put_alerts([])

      expect(ThresholdAlert.where(id: [mine_elsewhere.id, theirs_here.id]).count).to eq(2)
    end

    describe 'validation' do
      def field_errors
        response.parsed_body['fields']
      end

      it 'refuses below >= above with too_large' do
        put_alerts(
          [{ sensor_name: 'AirBeam3-PM2.5',
             above: { threshold_value: 10, frequency: 1 },
             below: { threshold_value: 10, frequency: 1 } }],
        )

        expect(response).to have_http_status(:bad_request)
        expect(field_errors.dig('alerts', '0', 'below', 'threshold_value', 0, 'code')).to eq('too_large')
        expect(ThresholdAlert.count).to eq(0)
      end

      # Validation runs before any write: one bad entry must not delete the
      # streams left out of the body, nor update the valid entries.
      it 'leaves existing alerts untouched when any entry is invalid' do
        kept = create_alert!(stream: pm10, direction: 'above', threshold_value: 50)
        unchanged = create_alert!(stream: pm25, direction: 'above', threshold_value: 35)

        put_alerts(
          [{ sensor_name: 'AirBeam3-PM2.5',
             above: { threshold_value: 99, frequency: 1 },
             below: { threshold_value: 100, frequency: 1 } }],
        )

        expect(response).to have_http_status(:bad_request)
        expect(ThresholdAlert.pluck(:id)).to contain_exactly(kept.id, unchanged.id)
        expect(unchanged.reload.threshold_value).to eq(35)
      end

      it 'refuses a sensor the session does not have with not_found' do
        put_alerts([{ sensor_name: 'AirBeam3-RH', above: { threshold_value: 80, frequency: 1 } }])

        expect(response).to have_http_status(:bad_request)
        expect(field_errors.dig('alerts', '0', 'sensor_name', 0, 'code')).to eq('not_found')
      end

      it 'refuses the same stream twice with duplicate' do
        put_alerts(
          [{ sensor_name: 'AirBeam3-PM2.5', above: { threshold_value: 35, frequency: 1 } },
           { sensor_name: 'AirBeam3-PM2.5', below: { threshold_value: 5, frequency: 1 } }],
        )

        expect(field_errors.dig('alerts', '1', 'sensor_name', 0, 'code')).to eq('duplicate')
      end

      it 'refuses a frequency other than 1 or 24 with not_included' do
        put_alerts([{ sensor_name: 'AirBeam3-PM2.5', above: { threshold_value: 35, frequency: 5 } }])

        expect(field_errors.dig('alerts', '0', 'above', 'frequency', 0, 'code')).to eq('not_included')
      end

      it 'refuses a missing alerts key' do
        put alerts_path, params: {}.to_json, headers: headers

        expect(field_errors.dig('alerts', 0, 'code')).to eq('missing')
      end
    end
  end

  describe 'the legacy /api/fixed/threshold_alerts endpoints' do
    def basic_headers
      { 'ACCEPT' => 'application/json',
        'Authorization' => "Basic #{Base64.strict_encode64("#{user.authentication_token}:X")}" }
    end

    before do
      put_alerts(
        [{ sensor_name: 'AirBeam3-PM2.5',
           above: { threshold_value: 35, frequency: 1 },
           below: { threshold_value: 5, frequency: 24 } }],
      )
    end

    it 'list only the above alert' do
      get '/api/fixed/threshold_alerts', headers: basic_headers

      expect(response.parsed_body.map { |a| a['threshold_value'] }).to eq([35.0])
    end

    it 'refuse to delete a below alert' do
      below = ThresholdAlert.below.sole

      delete "/api/fixed/threshold_alerts/#{below.id}", headers: basic_headers

      expect(response).to have_http_status(:unauthorized)
      expect(ThresholdAlert.exists?(below.id)).to be(true)
    end

    # All writers share ThresholdAlerts::UserLock, so a legacy save can neither
    # break a concurrent v3 replace nor be silently undone by it.
    context 'while another save holds the user lock' do
      before do
        allow(ThresholdAlerts::UserLock).to receive(:acquire!)
          .and_raise(ActiveRecord::LockWaitTimeout)
      end

      it 'answer DELETE with 503 and keep the alert' do
        above = ThresholdAlert.above.sole

        delete "/api/fixed/threshold_alerts/#{above.id}", headers: basic_headers

        expect(response).to have_http_status(:service_unavailable)
        expect(ThresholdAlert.exists?(above.id)).to be(true)
      end

      it 'answer POST with 400 and create nothing' do
        create(:stream, :fixed, session: session_record, sensor_name: 'AirBeam3-RH')

        post '/api/fixed/threshold_alerts',
             params: { data: { sensor_name: 'AirBeam3-RH', session_uuid: session_record.uuid,
                               threshold_value: 80, frequency: 1, timezone_offset: 0 } }.to_json,
             headers: basic_headers.merge('CONTENT_TYPE' => 'application/json')

        expect(response).to have_http_status(:bad_request)
        expect(ThresholdAlert.count).to eq(2)
      end

      it 'answer the v3 PUT with 503 try_again_later' do
        put_alerts([])

        expect(response).to have_http_status(:service_unavailable)
        expect(response.parsed_body['error_code']).to eq('try_again_later')
        expect(response.headers['Retry-After']).to be_present
        expect(ThresholdAlert.count).to eq(2)
      end
    end

    it 'let an old app replace its above alert without touching the below one' do
      above = ThresholdAlert.above.sole

      delete "/api/fixed/threshold_alerts/#{above.id}", headers: basic_headers
      post '/api/fixed/threshold_alerts',
           params: { data: { sensor_name: 'AirBeam3-PM2.5', session_uuid: session_record.uuid,
                             threshold_value: 50, frequency: 1, timezone_offset: 0 } }.to_json,
           headers: basic_headers.merge('CONTENT_TYPE' => 'application/json')

      expect(response).to have_http_status(:created)
      expect(ThresholdAlert.where(stream: pm25).pluck(:direction, :threshold_value))
        .to contain_exactly(['above', 50.0], ['below', 5.0])
    end
  end
end
