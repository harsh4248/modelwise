require "bigdecimal"

module Staging
  class Normalizers
    class << self
      def per_token_to_per_million(price)
        value = parse_decimal(price)
        return nil if value.nil? || value.negative?

        (value * 1_000_000).round(6)
      end

      def per_million_price(price)
        value = parse_decimal(price)
        return nil if value.nil? || value.negative?

        value.round(6)
      end

      def seconds_to_ms(seconds)
        value = parse_decimal(seconds)
        return nil if value.nil?

        ms = (value * 1_000).round.to_i
        ms.positive? ? ms : nil
      end

      def positive_decimal(value, scale: 2)
        val = parse_decimal(value)
        return nil if val.nil?

        rounded = val.round(scale)
        rounded.positive? ? rounded : nil
      end

      def positive_integer(value)
        val = parse_integer(value)
        return nil if val.nil? || val <= 0

        val
      end

      private

      def parse_integer(value)
        return nil if value.nil?

        Integer(value.to_s.strip, 10)
      rescue ArgumentError, TypeError
        nil
      end

      def parse_decimal(raw)
        return nil if raw.nil?

        BigDecimal(raw.to_s.strip)
      rescue ArgumentError, TypeError
        nil
      end
    end
  end
end
