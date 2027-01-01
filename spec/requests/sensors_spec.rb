RSpec.describe 'Sensors', :with_admin_password do
  before do
    with_config_yaml
    login
  end

  describe 'GET /sensors' do
    it 'renders the sensors page' do
      get sensors_path

      expect(response).to have_http_status(:ok)
    end

    # The table renders in the same response as the page, so a hover-prefetched
    # navigation paints the full page without a second round trip.
    it 'renders the sensor table in the page response' do
      Configuration.current.update_sensor('inverter_power', { 'source' => 'senec' })

      get sensors_path

      aggregate_failures do
        expect(response.body).not_to include('loading="lazy"')
        expect(response.body).to include('inverter_power')
      end
    end

    it 'displays sensor group headers' do
      cookies[:preferences] = { hide_unused: false }.to_json

      get sensors_path

      SensorRegistry::GROUPS.except(:prices).each_key do |group|
        title = I18n.t("sensor_groups.#{group}")
        expect(response.body).to include(title)
      end
    end

    describe 'price sensors' do
      before { cookies[:preferences] = { hide_unused: false }.to_json }

      let(:title) { I18n.t('sensor_groups.prices') }

      it 'leaves them out while the dashboard runs on the stable channel' do
        get sensors_path

        expect(response.body).not_to include('electricity_price_1')
      end

      it 'offers them on the development channel' do
        Configuration.current.update('dashboard', { 'image' => 'ghcr.io/solectrus/solectrus:develop' })

        get sensors_path

        expect(response.body).to include(title, 'electricity_price_1', 'feed_in_price_5')
      end

      it 'keeps a configured one on display after a switch back to stable' do
        Configuration.current.update_sensor('feed_in_price_1', { 'source' => 'external', 'measurement' => 'prices',
                                                                 'field' => 'feed_in' })

        get sensors_path

        expect(response.body).to include(title, 'feed_in_price_1')
      end
    end

    it 'displays enabled sensors' do
      config = Configuration.current
      config.update_sensor('inverter_power', { 'source' => 'senec' })

      get sensors_path

      expect(response.body).to include('inverter_power')
    end

    it 'shows the services nav tab but no start button when no sensors are configured' do
      get sensors_path

      expect(response.body).to include("href=\"#{services_path}\"")
      expect(response.body).not_to include('fa-solid fa-play')
    end

    it 'shows the services nav tab and start button once the configuration is complete' do
      # A singleton that carries the state of earlier examples.
      Orchestration::StackStatus.reset!
      Configuration.current.update_sensor('inverter_power', { 'source' => 'senec' })
      Configuration.current.update(:senec, { 'version' => 4 })
      Configuration.current.update('system_general', { 'installation_date' => '2024-01-15' })

      get sensors_path

      expect(response.body).to include("href=\"#{services_path}\"")
      expect(response.body).to include('fa-solid fa-play')
    end

    it 'hides the compose.yaml/.env file links when no sensors are configured' do
      get sensors_path

      aggregate_failures do
        expect(response.body).not_to include(file_path('compose'))
        expect(response.body).not_to include(file_path('env'))
      end
    end

    it 'shows the compose.yaml/.env file links once a sensor is configured' do
      Configuration.current.update_sensor('inverter_power', { 'source' => 'senec' })

      get sensors_path

      aggregate_failures do
        expect(response.body).to include(file_path('compose'))
        expect(response.body).to include(file_path('env'))
      end
    end

    # The remote read endpoint is often unavailable (write-only Ingest
    # service, reverse proxy without /api/v2, etc.) — skipping the query
    # avoids one 404 per mapping per request.
    it 'does not query InfluxDB in collectors_only mode' do
      with_config_yaml(
        'deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY },
        'influxdb' => { 'host' => 'remote.example', 'port' => '443', 'schema' => 'https',
                        'token' => 't', 'org' => 'o', 'bucket' => 'b' },
        'sensors' => { 'inverter_power' => { 'source' => 'senec' } },
      )

      get sensors_path

      expect(WebMock).not_to have_requested(:post, /remote\.example/)
    end

    # Sensor canonicalization happens on the remote dashboard host in
    # collectors_only mode, so /sensors has no meaning locally.
    it 'redirects to datasources in collectors_only mode' do
      with_config_yaml('deployment' => { 'mode' => ConfigSchema::MODE_COLLECTORS_ONLY },
                       'influxdb' => { 'host' => 'influx.example.com' })

      get sensors_path

      expect(response).to redirect_to(datasources_path)
    end
  end
end
