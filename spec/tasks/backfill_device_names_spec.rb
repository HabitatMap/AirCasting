require 'rails_helper'
require 'rake'

# The cutoff is the whole safety argument: names last touched before the deploy
# are session titles written by the old creators; names touched since were set
# through the rename endpoint and must survive.
describe 'devices:backfill_names' do
  before(:all) do
    Rails.application.load_tasks unless Rake::Task.task_defined?('devices:backfill_names')
  end

  let(:deploy_time) { 2.days.ago.utc.change(usec: 0) }

  # Returns [stdout, stderr]. `abort` raises SystemExit and prints to stderr.
  def run_task(env = {})
    env.each { |key, value| ENV[key.to_s] = value.to_s }
    original_stdout, original_stderr = $stdout, $stderr
    $stdout = StringIO.new
    $stderr = StringIO.new
    begin
      Rake::Task['devices:backfill_names'].reenable
      Rake::Task['devices:backfill_names'].invoke
    rescue SystemExit
      # abort — asserted through stderr
    ensure
      out, err = $stdout.string, $stderr.string
      $stdout, $stderr = original_stdout, original_stderr
      env.each_key { |key| ENV.delete(key.to_s) }
    end
    [out, err]
  end

  def device(name:, updated_at:, mac_address: nil, model: 'AirBeamMini')
    attrs = { name: name, model: model }
    attrs[:mac_address] = mac_address if mac_address
    create(:device, **attrs).tap { |d| d.update_columns(updated_at: updated_at) }
  end

  it 'sets old names and empty ones to <Model>:<mac>, keeping later labels' do
    title = device(name: 'Morning bike ride', updated_at: deploy_time - 1.day,
                   mac_address: 'CC8DA2692E7C')
    empty = device(name: nil, updated_at: deploy_time + 1.hour,
                   mac_address: 'AA:BB:CC:DD:EE:FF', model: 'AirBeam3')
    label = device(name: 'Backpack', updated_at: deploy_time + 1.hour)

    out, = run_task(BEFORE: deploy_time.iso8601)

    expect(title.reload.name).to eq('AirBeamMini:cc8da2692e7c')
    expect(empty.reload.name).to eq('AirBeam3:aa:bb:cc:dd:ee:ff')
    expect(label.reload.name).to eq('Backpack')
    expect(out).to include('2 device names to set', '(1 written before', '1 empty)',
                           '1 names updated since then are kept', 'Set 2 device names')
  end

  it 'writes the same string as Device#sensor_package_name' do
    record = device(name: nil, updated_at: deploy_time - 1.day, mac_address: 'Ab:Cd:EF:01:23:45')

    run_task(BEFORE: deploy_time.iso8601)

    expect(record.reload.name).to eq(record.sensor_package_name)
  end

  it 'names the phone microphone Builtin, its sensor_package_name' do
    mic = device(name: nil, updated_at: deploy_time - 1.day, mac_address: 'Builtin', model: 'Phone Microphone')

    run_task(BEFORE: deploy_time.iso8601)

    expect(mic.reload.name).to eq('Builtin')
  end

  it 'leaves updated_at as it was, so a rerun selects the same rows' do
    title = device(name: 'Morning bike ride', updated_at: deploy_time - 1.day)

    run_task(BEFORE: deploy_time.iso8601)

    expect(title.reload.updated_at).to eq(deploy_time - 1.day)
  end

  it 'writes nothing with DRY_RUN' do
    title = device(name: 'Morning bike ride', updated_at: deploy_time - 1.day)

    out, = run_task(BEFORE: deploy_time.iso8601, DRY_RUN: 1)

    expect(title.reload.name).to eq('Morning bike ride')
    expect(out).to include('DRY_RUN set')
  end

  it 'refuses to run without a parseable BEFORE' do
    title = device(name: 'Morning bike ride', updated_at: deploy_time - 1.day)

    [{}, { BEFORE: 'yesterday' }].each do |env|
      _, err = run_task(env)
      expect(err).to include('BEFORE must be the ISO 8601 deploy time')
    end
    expect(title.reload.name).to eq('Morning bike ride')
  end

  it 'refuses a BEFORE in the future' do
    title = device(name: 'Morning bike ride', updated_at: Time.current - 1.day)

    _, err = run_task(BEFORE: (Time.current + 1.day).iso8601)

    expect(err).to include('BEFORE is in the future')
    expect(title.reload.name).to eq('Morning bike ride')
  end
end
