class CommunicationError < StandardError
  attr_reader :request, :response_code, :response_body, :message

  def initialize(request, response_code, response_body = nil)
    @request = request
    @response_code = response_code
    @response_body = response_body

    # No request body here: the message ends up in the log, the body is personal data.
    @message = "Registry integration error. Request: #{request.uri}, Response: #{response_code}"

    super(message)
  end
end
