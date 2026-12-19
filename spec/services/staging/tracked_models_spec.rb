require "rails_helper"
require "tempfile"

RSpec.describe Staging::TrackedModels do
  describe "default config/tracked_models.yml" do
    subject(:crosswalk) { described_class.load }

    it "loads all 10 tracked models with valid slugs, provider slugs, and source mappings" do
      expect(crosswalk.all.size).to eq(10)

      seeded_provider_slugs = %w[openai anthropic google mistral meta]
      crosswalk.all.each do |entry|
        expect(entry.slug).to match(AiModel::SLUG_FORMAT)
        expect(entry.name).to be_present
        expect(seeded_provider_slugs).to include(entry.provider_slug)
        expect(entry.openrouter_id).to be_present
        expect(entry.artificial_analysis_slug).to be_present
      end
    end

    it "supports deterministic lookup by canonical slug, openrouter_id, and artificial_analysis_slug" do
      by_slug = crosswalk.find_by_slug("gpt-6.3-astra")
      by_or = crosswalk.find_by_openrouter_id("openai/gpt-6.3-astra")
      by_aa = crosswalk.find_by_artificial_analysis_slug("gpt-6-3-astra")

      expect(by_slug).to eq(by_or)
      expect(by_slug).to eq(by_aa)
      expect(by_slug.provider_slug).to eq("openai")
    end
  end

  describe "validation errors" do
    def with_temp_yaml(content)
      Tempfile.create([ "tracked_models", ".yml" ]) do |file|
        file.write(content)
        file.flush
        yield file.path
      end
    end

    it "allows a model mapped to only one external source" do
      yaml = <<~YAML
        models:
          - slug: custom-model
            name: Custom Model
            provider_slug: openai
            openrouter_id: openai/custom-model
            artificial_analysis_slug: null
      YAML

      with_temp_yaml(yaml) do |path|
        crosswalk = described_class.load(path)
        expect(crosswalk.find_by_slug("custom-model").artificial_analysis_slug).to be_nil
      end
    end

    it "raises InvalidConfigError when a model has no external source IDs" do
      yaml = <<~YAML
        models:
          - slug: orphan-model
            name: Orphan Model
            provider_slug: openai
            openrouter_id: null
            artificial_analysis_slug: null
      YAML

      with_temp_yaml(yaml) do |path|
        expect { described_class.load(path) }.to raise_error(described_class::InvalidConfigError, /at least one external source ID/)
      end
    end

    it "raises InvalidConfigError on duplicate slugs or source IDs" do
      yaml = <<~YAML
        models:
          - slug: model-a
            name: Model A
            provider_slug: openai
            openrouter_id: openai/same-id
            artificial_analysis_slug: model-a
          - slug: model-b
            name: Model B
            provider_slug: openai
            openrouter_id: openai/same-id
            artificial_analysis_slug: model-b
      YAML

      with_temp_yaml(yaml) do |path|
        expect { described_class.load(path) }.to raise_error(described_class::InvalidConfigError, /Duplicate openrouter_id/)
      end
    end
  end
end
