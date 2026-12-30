# frozen_string_literal: true

require 'time'

module Lightspeed
  class HttpError < StandardError
    attr_accessor :response_headers
    def initialize(headers)
      @response_headers = headers
    end
  end

  class BadRequest < HttpError; end
  class Unauthorized < HttpError; end
  class Forbidden < HttpError; end
  class NotFound < HttpError; end
  class MethodNotAllowed < HttpError; end
  class NotAccepted < HttpError; end
  class TimeOut < HttpError; end
  class ResourceConflict < HttpError; end
  class UnprocessableEntity < HttpError; end
  class TooManyRequests < HttpError; end
  class InternalServerError < HttpError; end
  class BadGateway < HttpError; end
  class ServiceUnavailable < HttpError; end
  class GatewayTimeout < HttpError; end
  class BandwidthLimitExceeded < HttpError; end

  # No response was received: timeout, connection reset, DNS or TLS failure.
  # The original Faraday error is available as #cause.
  class ConnectionError < HttpError; end

  class ScopeError < StandardError
    def initialize(resource_class, action, required_scope)
      required_array = Array(required_scope)
      class_name = resource_class.is_a?(Module) ? (resource_class.name || resource_class.to_s) : resource_class.to_s
      scope_description = if required_array.length == 1
        "'#{required_array.first}'"
      else
        "one of #{required_array.map { |s| "'#{s}'" }.join(', ')}"
      end
      super(
        "#{class_name}.#{action} requires OAuth scope #{scope_description}. " \
        "Add it to your Lightspeed.configure block: config.scopes = #{required_array.inspect}"
      )
    end
  end

  module HttpErrors
    ERRORS = {
      400 => Lightspeed::BadRequest,
      401 => Lightspeed::Unauthorized,
      403 => Lightspeed::Forbidden,
      404 => Lightspeed::NotFound,
      405 => Lightspeed::MethodNotAllowed,
      406 => Lightspeed::NotAccepted,
      408 => Lightspeed::TimeOut,
      409 => Lightspeed::ResourceConflict,
      422 => Lightspeed::UnprocessableEntity,
      429 => Lightspeed::TooManyRequests,
      500 => Lightspeed::InternalServerError,
      502 => Lightspeed::BadGateway,
      503 => Lightspeed::ServiceUnavailable,
      504 => Lightspeed::GatewayTimeout,
      509 => Lightspeed::BandwidthLimitExceeded
    }.freeze

    def throw_http_exception!(code, env)
      return unless ERRORS.keys.include? code
      response_headers = parse_error_body(env.body)
      retry_after = retry_after_seconds(env[:response_headers])
      response_headers[:retry_after] = retry_after if retry_after
      message = error_message(response_headers) || env.body.to_s
      message = ERRORS[code].name if message.empty?
      raise ERRORS[code].new(response_headers), message
    end

    private

    # Retry-After is a number of seconds or an HTTP date. Returns whole seconds, or nil.
    def retry_after_seconds(headers)
      value = headers&.[]('Retry-After') || headers&.[]('X-Retry-After')
      return unless value

      Integer(value, exception: false) || [(Time.httpdate(value) - Time.now).ceil, 0].max
    rescue ArgumentError
      nil
    end

    def parse_error_body(body)
      parsed = Oj.load(body.to_s, symbol_keys: true)
      parsed.is_a?(Hash) ? parsed : {}
    rescue StandardError
      {}
    end

    # Builds a readable message from the usual error fields, or nil if there are none.
    def error_message(body)
      parts = body.values_at(:error, :message, :errors, :fields).map { |value| describe_error(value) }
      parts = parts.reject(&:empty?).uniq
      parts.join(': ') unless parts.empty?
    end

    def describe_error(value)
      case value
      when Hash
        return describe_error(value[:message]) if value[:message]

        value.map { |field, detail| "#{field}: #{describe_error(detail)}" }.join('; ')
      when Array then value.map { |item| describe_error(item) }.join(', ')
      else value.to_s
      end
    end
  end
end
