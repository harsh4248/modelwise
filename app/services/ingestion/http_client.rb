module Ingestion
  class HttpClient
    DEFAULT_OPEN_TIMEOUT = 10
    DEFAULT_READ_TIMEOUT = 30
    USER_AGENT = "Modelwise/1.0"

    def self.build(url:, headers: {})
      Faraday.new(url: url) do |conn|
        conn.options.open_timeout = DEFAULT_OPEN_TIMEOUT
        conn.options.timeout = DEFAULT_READ_TIMEOUT
        conn.headers["User-Agent"] = USER_AGENT
        headers.each { |key, value| conn.headers[key] = value }
      end
    end
  end
end
