module Ingestion
  module Sources
    class ArtificialAnalysis
      BASE_URL = "https://artificialanalysis.ai"
      DEFAULT_PATH = "/api/v2/language/models/free"
      API_KEY_ENV_VAR = "ARTIFICIAL_ANALYSIS_API"

      def initialize(api_key: ENV[API_KEY_ENV_VAR], path: DEFAULT_PATH)
        @api_key = api_key
        @path = path
      end

      def name
        "artificial_analysis"
      end

      def base_url
        BASE_URL
      end

      def path
        @path
      end

      def headers
        if @api_key.blank?
          raise ArgumentError, "#{API_KEY_ENV_VAR} environment variable is not set"
        end

        {
          "Accept" => "application/json",
          "x-api-key" => @api_key
        }
      end
    end
  end
end
