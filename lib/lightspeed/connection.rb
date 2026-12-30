# frozen_string_literal: true

require 'faraday/retry'

module Lightspeed
  module Connection
    HEADERS = {
      'accept' => 'application/json'
    }.freeze

    def self.build(config)
      Faraday.new(url: config.api_url) do |conn|
        conn.options[:timeout] = 120
        conn.options[:context] = { lightspeed_api_version: configured_version(config) }
        conn.request config[:request_type] || :json
        conn.headers = HEADERS

        # Add retry logic for rate limits and transient failures
        conn.request :retry,
                     max: 3,
                     interval: 0.5,
                     interval_randomness: 0.5,
                     backoff_factor: 2,
                     retry_statuses: [429, 503],
                     exceptions: [Lightspeed::TooManyRequests, Lightspeed::ServiceUnavailable],
                     methods: %i[get put delete],
                     # A POST may have been processed despite a 503, and resending it could
                     # create a duplicate. A 429 was rejected, so it is safe to resend.
                     retry_if: ->(_env, exception) { exception.is_a?(Lightspeed::TooManyRequests) },
                     retry_block: lambda { |env:, options:, retry_count:, exception:, will_retry_in:|
                       # Respect Retry-After header if present (from exception or response)
                       retry_after = if exception.respond_to?(:response_headers)
                                       exception.response_headers[:retry_after]
                                     elsif env.response_headers
                                       env.response_headers['Retry-After']
                                     end

                       if retry_after && retry_after.is_a?(Integer)
                         # retry_after is already in seconds
                         sleep(retry_after) if retry_after.positive? && retry_after < 60
                       elsif retry_after.is_a?(String)
                         retry_after_date = Time.httpdate(retry_after) rescue nil
                         if retry_after_date
                           sleep_time = [(retry_after_date - Time.now).to_f, 0].max
                           sleep(sleep_time) if sleep_time.positive? && sleep_time < 60
                         end
                       end
                     }

        conn.use Lightspeed::Middleware::Auth, config
        conn.use Lightspeed::Middleware::HttpException
        # config.adapter takes a Faraday adapter name, optionally with its options,
        # e.g. :net_http_persistent or [:net_http_persistent, { pool_size: 5 }]
        conn.adapter(*Array(config[:adapter] || Faraday.default_adapter))
      end
    end

    # The api_version set in +config+, or nil if it is missing or blank (such as an empty ENV value).
    def self.configured_version(config)
      version = config&.api_version.to_s.strip
      version unless version.empty?
    end

    # The api_version +connection+ was built with, if any.
    def self.api_version(connection)
      connection&.options&.context&.dig(:lightspeed_api_version)
    end
  end
end
