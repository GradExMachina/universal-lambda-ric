require_relative 'bindings/ruby/ric'

# Leave the RIC's loader, marshaller, context, logging and error formatting intact.
module UniversalRapid
  HEADERS = %w[lambda-runtime-deadline-ms lambda-runtime-aws-request-id
               lambda-runtime-trace-id lambda-runtime-invoked-function-arn
               lambda-runtime-client-context lambda-runtime-cognito-identity
               lambda-runtime-aws-tenant-id content-type lambda-runtime-invocation-id].freeze
  Request = Data.define(:body, :headers) do
    def [](name) = headers[name.downcase]
  end

  def initialize(address, agent)
    @client = Fadews::Client.new(address || RapidClient::LAMBDA_DEFAULT_SERVER_ADDRESS, agent)
  end

  def next_invocation
    unless @ready
      if defined?(LambdaHooks)
        @client.snapstart(LambdaHooks.method(:before_snapshot), LambdaHooks.method(:after_restore))
      end
      @ready = true
    end
    @event = nil
    @event = @client.poll
    headers = HEADERS.zip(@event.deconstruct.drop(1)).to_h.reject { |_, v| v.empty? }
    [@event.request_id, Request.new(@event.body, headers)]
  end

  def send_response(request_id:, response_object:, content_type: 'application/json')
    raise 'request mismatch' unless @event.request_id == request_id
    body = content_type == 'application/unknown' ? response_object.read : response_object
    @client.respond(@event, body, content_type)
  end

  def send_error_response(request_id:, error_object:, error:, xray_cause:)
    raise 'request mismatch' unless @event.request_id == request_id
    cause = xray_cause.bytesize < RapidClient::MAX_HEADER_SIZE_BYTES ? xray_cause : ''
    @client.invocation_error(@event, error_object.to_json, error.runtime_error_type, cause)
  end

  def send_init_error(error_object:, error:)
    @client.init_error(error.runtime_error_type, error_object.to_json)
  end
end
RapidClient.prepend(UniversalRapid)
