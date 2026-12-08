class RegistryConnector
  HTTP_SUCCESS = '200'.freeze
  HTTP_CREATED = '201'.freeze
  BASE_URL = URI(ENV['registry_api_url']).freeze
  BASE_KEY = "Basic #{ENV['registry_api_key']}".freeze

  OPEN_TIMEOUT = 5 # seconds
  READ_TIMEOUT = 10 # seconds

  REQUEST_CLASSES = { post: Net::HTTP::Post, put: Net::HTTP::Put }.freeze

  # The registry did not answer at all. Without these the caller would get an exception instead of
  # a plain false, and the user would see a 500 page instead of "try again later".
  NETWORK_ERRORS = [Net::OpenTimeout, Net::ReadTimeout, Errno::ECONNREFUSED, Errno::ECONNRESET,
                    Errno::EHOSTUNREACH, Errno::ETIMEDOUT, SocketError, IOError,
                    OpenSSL::SSL::SSLError, JSON::ParserError].freeze

  def self.do_save(data)
    submit(url: BASE_URL, type: :post, data: data)
  end

  def self.do_update(id:, data:)
    submit(url: record_url(id), type: :put, data: data)
  end

  def self.submit(url:, type:, data:)
    request = build_request(url: url, type: type)
    request.body = { contact_request: data }.to_json
    perform_request(request, url)
  rescue CommunicationError => e
    log_failure(e, type, url, 'communication_error', response_body: e.response_body)
    false
  rescue *NETWORK_ERRORS => e
    log_failure(e, type, url, 'network_error')
    false
  rescue StandardError => e
    log_failure(e, type, url, 'unexpected_error')
    false
  end
  private_class_method :submit

  def self.perform_request(request, url)
    response = Net::HTTP.start(url.host, url.port,
                               use_ssl: url.scheme == 'https',
                               open_timeout: OPEN_TIMEOUT,
                               read_timeout: READ_TIMEOUT) do |http|
      http.request(request)
    end

    code = response.code.to_s
    Rails.logger.info("Registry integration: #{request.method} #{url} -> #{code}")
    return JSON.parse(response.body) if [HTTP_CREATED, HTTP_SUCCESS].include?(code)

    raise CommunicationError.new(request, code, response.body)
  end
  private_class_method :perform_request

  def self.build_request(url:, type:)
    REQUEST_CLASSES.fetch(type).new(
      url,
      'Content-Type': 'application/json',
      "Authorization": BASE_KEY
    )
  end
  private_class_method :build_request

  # URI.join drops the last path segment when the base has no trailing slash, which would turn
  # every update into a request to a non-existent endpoint. Build the path by hand instead, so a
  # missing slash in `registry_api_url` cannot break updates.
  def self.record_url(id)
    URI("#{BASE_URL.to_s.chomp('/')}/#{id}")
  end
  private_class_method :record_url

  # One JSON object per line so the log pipeline can index the failures by event.
  # Deliberately without the request body: it carries the name, the email address and the IP of
  # the person behind the contact request, and those have no business being in an application log.
  def self.log_failure(error, type, url, event, response_body: nil)
    Rails.logger.error({
      timestamp: Time.current.utc.iso8601(3),
      level: 'error',
      message: "Registry API #{event.tr('_', ' ')}",
      event: "registry.api.#{event}",
      service: 'rest-whois',
      environment: Rails.env,
      host: Socket.gethostname,
      pid: Process.pid,
      error: {
        type: error.class.name,
        message: error.message,
        stack: error.backtrace&.first(5)&.join(' | ')
      },
      details: {
        url: url.to_s,
        request_method: type.to_s.upcase,
        response_body: response_body
      },
      schema_version: '1.0.0',
      log_version: '1.0.0'
    }.to_json)
  end
  private_class_method :log_failure
end
