RSpec.describe Import::ConfigurationImporter::TibberExtractor do
  def extractor_for(scenario)
    base = Rails.root.join('spec/scenarios/import', scenario, 'input')
    compose = Compose::FILENAMES.lazy.map { |f| base.join(f) }.find(&:file?)
    described_class.new(Import::StackReader.new(compose_path: compose, env_path: base.join('.env')))
  end

  describe '#measurement' do
    it 'follows the measurement the collector is told to write into' do
      expect(extractor_for('with_tibber').measurement).to eq('Tibber')
    end

    it 'names nothing without a Tibber collector' do
      expect(extractor_for('full_stack').measurement).to be_nil
    end
  end
end
