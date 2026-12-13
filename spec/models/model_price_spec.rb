require "rails_helper"

RSpec.describe ModelPrice, type: :model do
  let(:provider) { Provider.create!(slug: "openai", name: "OpenAI") }
  let(:ai_model) { AiModel.create!(provider: provider, slug: "gpt-6.3-astra", name: "GPT-6.3 Astra") }

  describe ".record_price! (SCD Type 2 history)" do
    it "inserts the first price as open-ended (effective_to nil)" do
      t1 = Time.utc(2026, 12, 1, 0, 0, 0)

      price = described_class.record_price!(
        ai_model: ai_model,
        source: "openrouter",
        input_price_per_million: "8.00",
        output_price_per_million: "40.00",
        cached_input_price_per_million: "0.40",
        cache_write_price_per_million: "10.00",
        effective_at: t1
      )

      expect(price.effective_from).to eq(t1)
      expect(price.effective_to).to be_nil
      expect(price.currency).to eq("USD")
      expect(price.min_prompt_tokens).to eq(0)
    end

    it "is a no-op when prices are unchanged (including scale-6 rounding and stale retries)" do
      t1 = Time.utc(2026, 12, 1, 0, 0, 0)
      t2 = Time.utc(2026, 12, 2, 0, 0, 0)
      t0 = Time.utc(2026, 11, 30, 0, 0, 0)

      first = described_class.record_price!(
        ai_model: ai_model,
        source: "openrouter",
        input_price_per_million: "2.5000001",
        output_price_per_million: "10.00",
        effective_at: t1
      )

      same_newer = described_class.record_price!(
        ai_model: ai_model,
        source: "openrouter",
        input_price_per_million: "2.5000004",
        output_price_per_million: "10.0",
        effective_at: t2
      )

      same_stale = described_class.record_price!(
        ai_model: ai_model,
        source: "openrouter",
        input_price_per_million: "2.5",
        output_price_per_million: "10",
        effective_at: t0
      )

      expect(same_newer.id).to eq(first.id)
      expect(same_stale.id).to eq(first.id)
      expect(ai_model.model_prices.count).to eq(1)
    end

    it "closes the old row and inserts a new row when pricing changes, supporting point-in-time as_of queries" do
      t1 = Time.utc(2026, 12, 1, 0, 0, 0)
      t2 = Time.utc(2026, 12, 10, 0, 0, 0)

      first = described_class.record_price!(
        ai_model: ai_model,
        source: "openrouter",
        input_price_per_million: "8.00",
        output_price_per_million: "40.00",
        effective_at: t1
      )

      second = described_class.record_price!(
        ai_model: ai_model,
        source: "openrouter",
        input_price_per_million: "6.00",
        output_price_per_million: "30.00",
        effective_at: t2
      )

      expect(first.reload.effective_to).to eq(t2)
      expect(second.effective_from).to eq(t2)
      expect(second.effective_to).to be_nil

      expect(ai_model.model_prices.for_source("openrouter").as_of(Time.utc(2026, 12, 5))).to contain_exactly(first)
      expect(ai_model.model_prices.for_source("openrouter").as_of(t2)).to contain_exactly(second)
      expect(ai_model.model_prices.for_source("openrouter").as_of(Time.utc(2026, 12, 15))).to contain_exactly(second)
    end

    it "tracks separate independent histories per source and per min_prompt_tokens tier" do
      t1 = Time.utc(2026, 12, 1, 0, 0, 0)

      or_base = described_class.record_price!(
        ai_model: ai_model,
        source: "openrouter",
        min_prompt_tokens: 0,
        input_price_per_million: "8.00",
        output_price_per_million: "40.00",
        effective_at: t1
      )
      or_long = described_class.record_price!(
        ai_model: ai_model,
        source: "openrouter",
        min_prompt_tokens: 272_000,
        input_price_per_million: "16.00",
        output_price_per_million: "60.00",
        effective_at: t1
      )
      aa_base = described_class.record_price!(
        ai_model: ai_model,
        source: "artificial_analysis",
        min_prompt_tokens: 0,
        input_price_per_million: "8.10",
        output_price_per_million: "40.00",
        effective_at: t1
      )

      expect([ or_base, or_long, aa_base ].all? { |row| row.reload.effective_to.nil? }).to be(true)
      expect(ai_model.model_prices.current.count).to eq(3)
    end

    it "raises StalePriceError when a different price arrives with effective_at <= current effective_from" do
      t2 = Time.utc(2026, 12, 10, 0, 0, 0)
      t1 = Time.utc(2026, 12, 5, 0, 0, 0)

      described_class.record_price!(
        ai_model: ai_model,
        source: "openrouter",
        input_price_per_million: "8.00",
        output_price_per_million: "40.00",
        effective_at: t2
      )

      expect {
        described_class.record_price!(
          ai_model: ai_model,
          source: "openrouter",
          input_price_per_million: "9.00",
          output_price_per_million: "40.00",
          effective_at: t1
        )
      }.to raise_error(ModelPrice::StalePriceError)
    end
  end

  describe "immutability and PostgreSQL constraints" do
    it "prevents overwriting price fields or modifying an already-closed effective_to" do
      t1 = Time.utc(2026, 12, 1, 0, 0, 0)
      t2 = Time.utc(2026, 12, 5, 0, 0, 0)

      price = described_class.record_price!(
        ai_model: ai_model,
        source: "openrouter",
        input_price_per_million: "8.00",
        output_price_per_million: "40.00",
        effective_at: t1
      )

      expect(price.update(input_price_per_million: "1.00")).to be(false)
      expect(price.errors[:input_price_per_million].join).to include("cannot be modified")

      price.reload
      expect(price.update(effective_to: t2)).to be(true)
      expect(price.update(effective_to: t2 + 1.day)).to be(false)
    end

    it "blocks overlapping closed intervals at the database level via GiST exclusion constraint" do
      described_class.create!(
        ai_model: ai_model,
        source: "openrouter",
        min_prompt_tokens: 0,
        input_price_per_million: "8.00",
        output_price_per_million: "40.00",
        effective_from: Time.utc(2026, 12, 1),
        effective_to: Time.utc(2026, 12, 15)
      )

      overlapping = described_class.new(
        ai_model: ai_model,
        source: "openrouter",
        min_prompt_tokens: 0,
        input_price_per_million: "7.00",
        output_price_per_million: "35.00",
        effective_from: Time.utc(2026, 12, 10),
        effective_to: Time.utc(2026, 12, 20)
      )

      expect {
        overlapping.save!
      }.to raise_error(ActiveRecord::StatementInvalid, /model_prices_no_overlapping_periods/)
    end

    it "blocks two open rows for the same model, source, and tier at the database level" do
      t1 = Time.utc(2026, 12, 1)

      described_class.create!(
        ai_model: ai_model,
        source: "openrouter",
        min_prompt_tokens: 0,
        input_price_per_million: "8.00",
        output_price_per_million: "40.00",
        effective_from: t1
      )

      duplicate_open = described_class.new(
        ai_model: ai_model,
        source: "openrouter",
        min_prompt_tokens: 0,
        input_price_per_million: "9.00",
        output_price_per_million: "45.00",
        effective_from: t1 + 1.day
      )

      expect {
        duplicate_open.save!
      }.to raise_error(ActiveRecord::StatementInvalid)
    end

    it "enforces composite lineage foreign keys against source_runs and raw_payloads" do
      openrouter_run = SourceRun.start!(source: "openrouter")
      aa_run = SourceRun.start!(source: "artificial_analysis")
      aa_payload = RawPayload.capture!(source_run: aa_run, raw_body: '{"data":[]}', http_status: 200)

      mismatched_source = described_class.new(
        ai_model: ai_model,
        source: "openrouter",
        source_run: aa_run,
        input_price_per_million: "8.00",
        output_price_per_million: "40.00",
        effective_from: Time.utc(2026, 12, 1)
      )
      expect {
        mismatched_source.save!(validate: false)
      }.to raise_error(ActiveRecord::InvalidForeignKey, /fk_model_prices_source_run_and_source/)

      mismatched_payload = described_class.new(
        ai_model: ai_model,
        source: "openrouter",
        source_run: openrouter_run,
        raw_payload: aa_payload,
        input_price_per_million: "8.00",
        output_price_per_million: "40.00",
        effective_from: Time.utc(2026, 12, 1)
      )
      expect {
        mismatched_payload.save!(validate: false)
      }.to raise_error(ActiveRecord::InvalidForeignKey, /fk_model_prices_raw_payload_and_run/)
    end
  end
end
