RSpec.describe Orchestration::DashboardImage do
  # Unique per parallel worker so concurrent specs don't clobber each other.
  let(:data_path) { Rails.root.join("tmp/dashboard_image#{ENV.fetch('TEST_ENV_NUMBER', nil)}").to_s }
  let(:image) { 'ghcr.io/solectrus/solectrus:latest' }

  before do
    allow(Rails.configuration).to receive(:data_path).and_return(data_path)
    FileUtils.mkdir_p(data_path)
    File.write(File.join(data_path, 'compose.yaml'), "services:\n  dashboard:\n    image: #{image}\n")
    allow(Orchestration::DockerCli).to receive(:pull_image).and_return([true, ''])
  end

  after { FileUtils.rm_rf(data_path) }

  describe '.refresh' do
    it 'pulls the image of the dashboard' do
      described_class.refresh

      expect(Orchestration::DockerCli).to have_received(:pull_image).with(image, timeout: described_class::PULL_TIMEOUT)
    end

    # Such a host gets no updates either.
    it 'lets the dashboard start from the local image when the pull fails' do
      allow(Orchestration::DockerCli).to receive(:pull_image).and_return([false, "no registry\n"])

      expect { described_class.refresh }.not_to raise_error
    end

    it 'pulls nothing without a dashboard in the stack' do
      File.write(File.join(data_path, 'compose.yaml'), "services:\n  postgresql:\n    image: postgres\n")

      described_class.refresh

      expect(Orchestration::DockerCli).not_to have_received(:pull_image)
    end
  end
end
