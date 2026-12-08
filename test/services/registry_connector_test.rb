require 'test_helper'

class RegistryConnectorTest < ActiveSupport::TestCase
  REGISTRY_URL = 'http://registry:3000/api/v1/contact_requests/'.freeze

  def test_do_update_addresses_the_endpoint_of_a_single_record
    stub = stub_request(:put, 'http://registry:3000/api/v1/contact_requests/42')
           .to_return(status: 200, body: '{"id":42}', headers: {})

    assert_equal({ 'id' => 42 },
                 RegistryConnector.do_update(id: 42, data: { status: 'confirmed' }))
    assert_requested(stub)
  end

  def test_do_update_returns_false_when_the_registry_answers_with_an_error
    stub_request(:put, %r{contact_requests/42}).to_return(status: 502, body: '', headers: {})

    refute(RegistryConnector.do_update(id: 42, data: { status: 'confirmed' }))
  end

  # An unreachable registry used to escape as an exception and hit the user with a 500 page.
  def test_do_save_returns_false_when_the_registry_cannot_be_reached
    stub_request(:post, 'http://registry:3000/api/v1/contact_requests/').to_timeout

    refute(RegistryConnector.do_save(email: 'someone@example.test'))
  end
  {
    Net::OpenTimeout => 'network_error',
    SocketError => 'network_error',
    Errno::ECONNREFUSED => 'network_error',
    StandardError => 'unexpected_error'
  }.each do |error_class, event|
    test "do_save logs #{event} on #{error_class}" do
      stub_request(:post, REGISTRY_URL).to_raise(error_class.new('Simulated error'))

      log = capture_error_log { refute(RegistryConnector.do_save(email: 'someone@example.test')) }

      assert_equal "registry.api.#{event}", log['event']
      assert_equal "Registry API #{event.tr('_', ' ')}", log['message']
      assert_equal error_class.name, log['error']['type']
    end
  end

  test 'do_save logs communication_error with the response body' do
    stub_request(:post, REGISTRY_URL).to_return(status: 400, body: 'Error message')

    log = capture_error_log { refute(RegistryConnector.do_save(email: 'someone@example.test')) }

    assert_equal 'registry.api.communication_error', log['event']
    assert_equal 'Error message', log['details']['response_body']
  end

  test 'logged data contains the required fields and no request body' do
    stub_request(:post, REGISTRY_URL).to_timeout

    log = capture_error_log { RegistryConnector.do_save(email: 'someone@example.test') }

    assert log['timestamp']
    assert_equal 'error', log['level']
    assert_equal 'rest-whois', log['service']
    assert_equal Rails.env, log['environment']
    assert log['host']
    assert log['pid']
    assert log['error']['message']
    assert_equal REGISTRY_URL, log['details']['url']
    assert_equal 'POST', log['details']['request_method']
    assert log['schema_version']
    assert log['log_version']
    refute_includes log.to_json, 'someone@example.test'
  end

  test 'logged stack trace is truncated to five frames' do
    error = Net::OpenTimeout.new('Connection timeout')
    error.set_backtrace(%w[line1 line2 line3 line4 line5 line6])
    stub_request(:post, REGISTRY_URL).to_raise(error)

    stack = capture_error_log { RegistryConnector.do_save(email: 'someone@example.test') }['error']['stack']

    assert_equal 'line1 | line2 | line3 | line4 | line5', stack
  end

  private

  def capture_error_log(&)
    messages = []
    Rails.logger.stub(:error, ->(message) { messages << message }, &)
    assert_equal 1, messages.size, 'Expected exactly one error log line'
    JSON.parse(messages.last)
  end
end
