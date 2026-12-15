require 'rails_helper'
require 'rake'

describe 'phone_mic:unify_names' do
  before(:all) do
    Rails.application.load_tasks unless Rake::Task.task_defined?('phone_mic:unify_names')
  end

  let(:user) { create(:user) }

  # Returns [stdout, stderr]. `abort` raises SystemExit and prints to stderr.
  def run_task(env = {})
    env.each { |key, value| ENV[key.to_s] = value.to_s }
    original_stdout, original_stderr = $stdout, $stderr
    $stdout = StringIO.new
    $stderr = StringIO.new
    begin
      Rake::Task['phone_mic:unify_names'].reenable
      Rake::Task['phone_mic:unify_names'].invoke
    rescue SystemExit
      # abort — asserted through stderr
    ensure
      out, err = $stdout.string, $stderr.string
      $stdout, $stderr = original_stdout, original_stderr
      env.each_key { |key| ENV.delete(key.to_s) }
    end
    [out, err]
  end

  # As written before the server mapped the phone microphone to 'Builtin'.
  def kmp_mic_stream
    mic = create(:device, user: user, mac_address: 'Builtin', model: 'Phone Microphone',
                          name: 'Phone Microphone:builtin')
    session = create(:mobile_session, user: user, device: mic)
    create(:stream, session: session, sensor_name: 'Phone Microphone',
                    sensor_package_name: 'Phone Microphone:builtin')
  end

  it 'relabels phone-mic streams and names the device Builtin' do
    stream = kmp_mic_stream

    out, = run_task

    expect(stream.reload.sensor_package_name).to eq('Builtin')
    expect(stream.session.device.reload.name).to eq('Builtin')
    expect(out).to include('1 streams to relabel', '1 device names to set', 'Relabelled 1 streams, set 1 device names')
  end

  it 'leaves AirBeam streams and devices alone' do
    airbeam = create(:device, user: user, mac_address: 'CC8DA2692E7C', name: 'Backpack')
    session = create(:mobile_session, user: user, device: airbeam)
    stream = create(:stream, session: session, sensor_package_name: 'AirBeamMini:cc8da2692e7c')

    run_task

    expect(stream.reload.sensor_package_name).to eq('AirBeamMini:cc8da2692e7c')
    expect(airbeam.reload.name).to eq('Backpack')
  end

  it 'leaves the device\'s updated_at and the session\'s version alone, and is a no-op on a rerun' do
    stream = kmp_mic_stream
    session = stream.session
    device_updated_at = session.device.reload.updated_at
    version = session.reload.version

    run_task
    out, = run_task

    expect(session.device.reload.updated_at).to eq(device_updated_at)
    expect(session.reload.version).to eq(version)
    expect(out).to include('Nothing to unify.')
  end

  it 'writes nothing with DRY_RUN' do
    stream = kmp_mic_stream

    out, = run_task(DRY_RUN: 1)

    expect(stream.reload.sensor_package_name).to eq('Phone Microphone:builtin')
    expect(out).to include('DRY_RUN set')
  end

  it 'refuses a LOCK_TIMEOUT that is not an interval' do
    stream = kmp_mic_stream

    _, err = run_task(LOCK_TIMEOUT: "3s'; DROP TABLE streams; --")

    expect(err).to include('LOCK_TIMEOUT must be a Postgres interval')
    expect(stream.reload.sensor_package_name).to eq('Phone Microphone:builtin')
  end
end
