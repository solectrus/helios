require 'open3'

# The SurveyJS linter finds what a survey hides at runtime: a condition or a
# text that names a missing question, a duplicate name, an unknown property. It
# reads the surveys as HELIOS serves them, because the JSON files on disk are
# partly templates that the survey classes complete.
RSpec.describe 'Survey definitions' do
  def lint(surveys)
    stdout, stderr, status = Open3.capture3(
      'bun', Rails.root.join('spec/support/survey_lint.mjs').to_s,
      stdin_data: surveys.to_json, chdir: Rails.root.to_s
    )
    raise "survey_lint.mjs failed: #{stderr}" unless status.success?

    JSON.parse(stdout)
  end

  def served_surveys
    settings = Rails.root.glob('app/services/surveys/*/survey.json').map { |path| path.dirname.basename.to_s }

    surveys = (settings - %w[sensor]).index_with { |setting| Surveys::Builder.new(setting:).call }
    SensorRegistry::SENSORS.each_key do |sensor_name|
      surveys["sensor #{sensor_name}"] = Surveys::Builder.new(setting: 'sensor', sensor_name:).call
    end
    surveys.compact
  end

  it 'serves surveys without lint findings on a fresh installation' do
    with_config_yaml

    expect(lint(served_surveys)).to eq({})
  end

  it 'serves surveys without lint findings with every source set up' do
    with_config_yaml(
      'senec' => { 'adapter' => 'local', 'version' => '4', 'host' => 'senec.local' },
      'shelly' => { 'connection' => 'local' },
      'mqtt' => { 'broker_managed' => true },
      'forecast' => { 'forecast' => 'forecast.solar' },
      'sensors' => { 'inverter_power_forecast' => { 'source' => 'forecast', 'measurement' => 'Forecast' } },
    )

    expect(lint(served_surveys)).to eq({})
  end
end
