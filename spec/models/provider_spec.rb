require "rails_helper"

RSpec.describe Provider, type: :model do
  describe "validations and database constraints" do
    it "normalizes slug to lowercase and enforces uniqueness" do
      provider = described_class.create!(slug: " OpenAI ", name: "OpenAI")
      expect(provider.slug).to eq("openai")

      duplicate = described_class.new(slug: "openai", name: "OpenAI Inc")
      expect(duplicate).not_to be_valid
    end

    it "rejects invalid slug formats at the database level" do
      provider = described_class.new(slug: "bad slug!", name: "Bad Provider")

      expect {
        provider.save!(validate: false)
      }.to raise_error(ActiveRecord::StatementInvalid, /providers_slug_format_check/)
    end

    it "prevents deleting a provider that still owns ai_models" do
      provider = described_class.create!(slug: "anthropic", name: "Anthropic")
      AiModel.create!(provider: provider, slug: "claude-sonnet-4", name: "Claude Sonnet 4")

      expect { provider.destroy! }.to raise_error(ActiveRecord::DeleteRestrictionError)
    end
  end
end
