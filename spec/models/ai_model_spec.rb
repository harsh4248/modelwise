require "rails_helper"

RSpec.describe AiModel, type: :model do
  let(:provider) { Provider.create!(slug: "openai", name: "OpenAI") }

  describe "validations and database constraints" do
    it "allows version dots in slugs and enforces valid capabilities" do
      model = described_class.create!(
        provider: provider,
        slug: "GPT-6.3-Astra",
        name: "GPT-6.3 Astra",
        api_identifier: "openai/gpt-6.3-astra",
        context_window: 1_050_000,
        max_output_tokens: 128_000,
        tokens_per_second: 112.5,
        time_to_first_token_ms: 420,
        capabilities: { "vision" => true, "tool_calling" => true, "structured_output" => true }
      )

      expect(model.slug).to eq("gpt-6.3-astra")
      expect(model).to be_active
    end

    it "rejects unknown capability keys and non-boolean values" do
      model = described_class.new(
        provider: provider,
        slug: "gpt-4o",
        name: "GPT-4o",
        capabilities: { "supports_vision" => "yes" }
      )

      expect(model).not_to be_valid
      expect(model.errors[:capabilities].join).to include("unsupported keys")
      expect(model.errors[:capabilities].join).to include("booleans")
    end

    it "rejects non-object capabilities jsonb at the database level" do
      model = described_class.new(
        provider: provider,
        slug: "gpt-4o",
        name: "GPT-4o",
        capabilities: [ "vision" ]
      )

      expect {
        model.save!(validate: false)
      }.to raise_error(ActiveRecord::StatementInvalid, /ai_models_capabilities_object_check/)
    end

    it "rejects zero speed metrics at the database level" do
      model = described_class.new(
        provider: provider,
        slug: "gpt-4o",
        name: "GPT-4o",
        tokens_per_second: 0
      )

      expect {
        model.save!(validate: false)
      }.to raise_error(ActiveRecord::StatementInvalid, /ai_models_tokens_per_second_positive_check/)
    end

    it "allows multiple models with nil api_identifier while enforcing uniqueness when present" do
      described_class.create!(provider: provider, slug: "model-a", name: "Model A", api_identifier: nil)
      described_class.create!(provider: provider, slug: "model-b", name: "Model B", api_identifier: nil)
      described_class.create!(provider: provider, slug: "model-c", name: "Model C", api_identifier: "gpt-4o")

      duplicate_api_id = described_class.new(provider: provider, slug: "model-d", name: "Model D", api_identifier: "gpt-4o")
      expect(duplicate_api_id).not_to be_valid
    end
  end

  describe "#current_price" do
    it "returns the open base-tier price from the primary source" do
      model = described_class.create!(provider: provider, slug: "gpt-6.3-astra", name: "GPT-6.3 Astra")
      t1 = Time.utc(2026, 12, 1, 0, 0, 0)

      base_openrouter = ModelPrice.record_price!(
        ai_model: model,
        source: "openrouter",
        min_prompt_tokens: 0,
        input_price_per_million: "8.00",
        output_price_per_million: "40.00",
        effective_at: t1
      )
      ModelPrice.record_price!(
        ai_model: model,
        source: "openrouter",
        min_prompt_tokens: 272_000,
        input_price_per_million: "16.00",
        output_price_per_million: "60.00",
        effective_at: t1
      )
      ModelPrice.record_price!(
        ai_model: model,
        source: "artificial_analysis",
        min_prompt_tokens: 0,
        input_price_per_million: "7.50",
        output_price_per_million: "38.00",
        effective_at: t1
      )

      expect(model.reload.current_price).to eq(base_openrouter)
    end
  end
end
