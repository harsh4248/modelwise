require "rails_helper"

RSpec.describe TaskType, type: :model do
  describe "validations and database constraints" do
    it "creates a valid task type with normalized slug and positive token profile" do
      task = described_class.create!(
        slug: " Long_Document_Analysis ",
        name: "Long-Document Analysis",
        typical_input_tokens: 250_000,
        typical_output_tokens: 2_000
      )

      expect(task.slug).to eq("long_document_analysis")
    end

    it "rejects non-positive token profiles at the database level" do
      task = described_class.new(
        slug: "coding",
        name: "Coding",
        typical_input_tokens: 0,
        typical_output_tokens: 1_000
      )

      expect {
        task.save!(validate: false)
      }.to raise_error(ActiveRecord::StatementInvalid, /task_types_typical_input_tokens_positive_check/)
    end
  end
end
