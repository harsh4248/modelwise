module Ingestion
  module Sources
    class Openrouter
      BASE_URL = "https://openrouter.ai"
      PATH = "/api/v1/models"

      def name
        "openrouter"
      end

      def base_url
        BASE_URL
      end

      def path
        PATH
      end

      def headers
        base_headers = { "Accept" => "application/json" }
        api_key = ENV["OPENROUTER_API_KEY"]
        base_headers["Authorization"] = "Bearer #{api_key}" if api_key.present?
        base_headers
      end
    end
  end
end
