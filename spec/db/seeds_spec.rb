require "rails_helper"

RSpec.describe "db/seeds.rb" do
  def run_seeds
    load Rails.root.join("db/seeds.rb")
  end

  it "seeds all canonical providers and task types idempotently" do
    run_seeds

    expect(Provider.pluck(:slug)).to match_array(%w[openai anthropic google mistral meta])
    expect(TaskType.pluck(:slug)).to match_array(
      %w[coding summarization support_chat data_extraction long_document_analysis]
    )

    expect { run_seeds }.not_to change(Provider, :count)
    expect { run_seeds }.not_to change(TaskType, :count)
  end
end
