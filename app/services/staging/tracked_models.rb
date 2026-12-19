require "yaml"

module Staging
  class TrackedModels
    class InvalidConfigError < StandardError; end

    DEFAULT_PATH = Rails.root.join("config/tracked_models.yml")

    Entry = Data.define(:slug, :name, :provider_slug, :openrouter_id, :artificial_analysis_slug)

    def self.load(path = DEFAULT_PATH)
      new(path)
    end

    def initialize(path = DEFAULT_PATH)
      @path = Pathname(path)
      @entries = parse_and_validate!
      @by_slug = @entries.index_by(&:slug)
      @by_openrouter_id = @entries.each_with_object({}) { |e, h| h[e.openrouter_id] = e if e.openrouter_id.present? }
      @by_artificial_analysis_slug = @entries.each_with_object({}) { |e, h| h[e.artificial_analysis_slug] = e if e.artificial_analysis_slug.present? }
    end

    def all
      @entries
    end

    def find_by_slug(slug)
      @by_slug[slug.to_s.strip.downcase]
    end

    def find_by_openrouter_id(openrouter_id)
      @by_openrouter_id[openrouter_id]
    end

    def find_by_artificial_analysis_slug(aa_slug)
      @by_artificial_analysis_slug[aa_slug]
    end

    private

    def parse_and_validate!
      raw = YAML.safe_load_file(@path, permitted_classes: [], aliases: false)
      rows = raw.is_a?(Hash) ? raw["models"] : nil
      raise InvalidConfigError, "Expected top-level 'models' array in #{@path}" unless rows.is_a?(Array) && rows.any?

      entries = rows.map { |row| build_entry(row) }
      validate_uniqueness!(entries)
      entries.freeze
    end

    def build_entry(row)
      raise InvalidConfigError, "Each model entry must be a mapping" unless row.is_a?(Hash)

      slug = row["slug"].to_s.strip.downcase
      name = row["name"].to_s.strip
      provider_slug = row["provider_slug"].to_s.strip.downcase
      openrouter_id = row["openrouter_id"]&.to_s&.strip.presence
      aa_slug = row["artificial_analysis_slug"]&.to_s&.strip.presence

      raise InvalidConfigError, "Missing required slug/name/provider_slug in #{row.inspect}" if slug.empty? || name.empty? || provider_slug.empty?
      raise InvalidConfigError, "Invalid slug format: #{slug}" unless slug.match?(AiModel::SLUG_FORMAT)
      raise InvalidConfigError, "Model #{slug} must map at least one external source ID" if openrouter_id.nil? && aa_slug.nil?

      Entry.new(
        slug: slug,
        name: name,
        provider_slug: provider_slug,
        openrouter_id: openrouter_id,
        artificial_analysis_slug: aa_slug
      )
    end

    def validate_uniqueness!(entries)
      check_unique!(entries, :slug)
      check_unique!(entries, :openrouter_id)
      check_unique!(entries, :artificial_analysis_slug)
    end

    def check_unique!(entries, field)
      values = entries.map { |e| e.public_send(field) }.compact
      duplicates = values.tally.select { |_, count| count > 1 }.keys
      return if duplicates.empty?

      raise InvalidConfigError, "Duplicate #{field} values in crosswalk: #{duplicates.join(', ')}"
    end
  end
end
