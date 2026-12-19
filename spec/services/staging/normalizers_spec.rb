require "rails_helper"

RSpec.describe Staging::Normalizers do
  describe ".per_token_to_per_million" do
    it "converts OpenRouter per-token strings to per-million BigDecimals at scale 6" do
      prompt = described_class.per_token_to_per_million("0.000008")
      cache_read = described_class.per_token_to_per_million("0.0000004")
      free = described_class.per_token_to_per_million("0")
      rounded = described_class.per_token_to_per_million("0.0000000001234")

      expect(prompt).to be_a(BigDecimal)
      expect(prompt).to eq(BigDecimal("8.0"))
      expect(cache_read).to eq(BigDecimal("0.4"))
      expect(free).to eq(BigDecimal("0"))
      expect(rounded).to eq(BigDecimal("0.000123"))
    end

    it "returns nil for nil, blank, negative sentinels, and non-numeric strings" do
      [ nil, "", "   ", "-1", -0.0001, "N/A" ].each do |invalid|
        expect(described_class.per_token_to_per_million(invalid)).to be_nil
      end
    end
  end

  describe ".per_million_price" do
    it "normalizes per-million numbers and strings to BigDecimal at scale 6" do
      input = described_class.per_million_price(8)
      cache_hit = described_class.per_million_price(0.4)
      rounded = described_class.per_million_price("0.1234567")
      zero = described_class.per_million_price(0)

      expect(input).to be_a(BigDecimal)
      expect(input).to eq(BigDecimal("8.0"))
      expect(cache_hit).to eq(BigDecimal("0.4"))
      expect(rounded).to eq(BigDecimal("0.123457"))
      expect(zero).to eq(BigDecimal("0"))
    end

    it "returns nil for nil, blank, negative values, and non-numeric strings" do
      [ nil, "", "  ", -5, "-0.01", "bad" ].each do |invalid|
        expect(described_class.per_million_price(invalid)).to be_nil
      end
    end
  end

  describe ".seconds_to_ms" do
    it "converts positive seconds to rounded positive integer milliseconds" do
      astra_ttft = described_class.seconds_to_ms(138.61)
      fast_ttft = described_class.seconds_to_ms(0.42)
      rounded_ttft = described_class.seconds_to_ms(0.4256)

      expect(astra_ttft).to be_an(Integer)
      expect(astra_ttft).to eq(138_610)
      expect(fast_ttft).to eq(420)
      expect(rounded_ttft).to eq(426)
    end

    it "returns nil for zero, sub-millisecond values that round to zero, negative, or invalid inputs" do
      [ nil, 0, 0.0, 0.0001, -1.5, "", "bad" ].each do |invalid|
        expect(described_class.seconds_to_ms(invalid)).to be_nil
      end
    end
  end

  describe ".positive_decimal" do
    it "returns a positive BigDecimal rounded to the given scale (default 2)" do
      tps = described_class.positive_decimal(62)
      rounded = described_class.positive_decimal(116.896)

      expect(tps).to be_a(BigDecimal)
      expect(tps).to eq(BigDecimal("62.0"))
      expect(rounded).to eq(BigDecimal("116.90"))
    end

    it "returns nil for zero, negative, blank, or non-numeric inputs" do
      [ nil, 0, 0.0, -3.5, "", "bad" ].each do |invalid|
        expect(described_class.positive_decimal(invalid)).to be_nil
      end
    end
  end

  describe ".positive_integer" do
    it "parses positive integers and numeric strings" do
      expect(described_class.positive_integer(1_050_000)).to eq(1_050_000)
      expect(described_class.positive_integer("128000")).to eq(128_000)
    end

    it "returns nil for zero, negative, non-integer, blank, or invalid inputs" do
      [ nil, 0, -10, "", "  ", "abc", "12.5" ].each do |invalid|
        expect(described_class.positive_integer(invalid)).to be_nil
      end
    end
  end
end
