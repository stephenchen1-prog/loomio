# frozen_string_literal: true

require "minitest/autorun"
require_relative "../lib/recognition_webhook"

class RecognitionWebhookTest < Minitest::Test
  class FakeConnection
    attr_reader :requests

    def initialize(response)
      @response = response
      @requests = []
    end

    def request(request)
      @requests << request
      @response
    end
  end

  class FakeHttp
    class << self
      attr_accessor :response, :connection, :started_with

      def start(host, port, **options)
        self.started_with = { host: host, port: port, options: options }
        self.connection = FakeConnection.new(response)
        yield connection
      end
    end
  end

  class RecordingLogger
    attr_reader :warnings

    def initialize
      @warnings = []
    end

    def warn(message)
      @warnings << message
    end
  end

  def setup
    FakeHttp.started_with = nil
    FakeHttp.connection = nil
    FakeHttp.response = response(Net::HTTPSuccess, "200", "ok")
  end

  def test_proposal_passed_json_shape_and_delivery
    passed_at = Time.utc(2026, 12, 18, 17, 0, 0)
    payload = RecognitionWebhook.proposal_passed_payload(
      discussion_id: 42,
      title: "Fund the mediation",
      terms: {
        summary: "Pay for two mediation sessions.",
        amount: 12_500,
        currency: "USD",
        due_date: "2026-12-31",
        sla_extension_days: 14
      },
      passed_at: passed_at
    )

    delivered = RecognitionWebhook.deliver(
      payload,
      url: "http://127.0.0.1:5010/api/webhook/loomio",
      logger: RecordingLogger.new,
      http: FakeHttp
    )

    assert delivered
    assert_equal "127.0.0.1", FakeHttp.started_with[:host]
    assert_equal 5010, FakeHttp.started_with[:port]
    refute FakeHttp.started_with[:options][:use_ssl]
    assert_equal 2, FakeHttp.started_with[:options][:open_timeout]
    assert_equal 2, FakeHttp.started_with[:options][:read_timeout]

    request = FakeHttp.connection.requests.fetch(0)
    assert_equal "/api/webhook/loomio", request.path
    assert_equal "application/json; charset=utf-8", request["Content-Type"]
    data = JSON.parse(request.body)

    assert_equal %w[event discussion_id title terms passed_at], data.keys
    assert_equal "proposal_passed", data["event"]
    assert_equal 42, data["discussion_id"]
    assert_equal "Fund the mediation", data["title"]
    assert_equal "2026-12-18T17:00:00Z", data["passed_at"]
    assert_equal %w[summary amount currency due_date sla_extension_days], data["terms"].keys
    assert_equal "Pay for two mediation sessions.", data["terms"]["summary"]
    assert_equal 12_500, data["terms"]["amount"]
    assert_equal "USD", data["terms"]["currency"]
    assert_equal "2026-12-31", data["terms"]["due_date"]
    assert_equal 14, data["terms"]["sla_extension_days"]
  end

  def test_unanimous_agreement_requires_every_cast_vote_on_an_agree_option
    agree = { "id" => 1, "icon" => "agree", "vote_count" => 3 }
    abstain = { "id" => 2, "icon" => "abstain", "vote_count" => 0 }
    disagreement = { "id" => 3, "icon" => "disagree", "vote_count" => 1 }

    assert RecognitionWebhook.unanimous_agreement?(
      poll_type: "proposal", closed: true, cast_count: 3, none_count: 0, results: [agree, abstain]
    )
    refute RecognitionWebhook.unanimous_agreement?(
      poll_type: "proposal", closed: true, cast_count: 4, none_count: 0, results: [agree, disagreement]
    )
    refute RecognitionWebhook.unanimous_agreement?(
      poll_type: "proposal", closed: true, cast_count: 0, none_count: 0, results: [agree]
    )
    refute RecognitionWebhook.unanimous_agreement?(
      poll_type: "proposal", closed: true, cast_count: 3, none_count: 1, results: [agree]
    )
    refute RecognitionWebhook.unanimous_agreement?(
      poll_type: "proposal", closed: false, cast_count: 3, none_count: 0, results: [agree]
    )
  end

  def test_missing_terms_are_encoded_as_null
    payload = RecognitionWebhook.proposal_passed_payload(
      discussion_id: 7,
      title: "Minimal proposal",
      terms: { summary: "Only a summary" },
      passed_at: Time.utc(2026, 12, 18, 17, 0, 0)
    )

    assert_equal %w[summary amount currency due_date sla_extension_days], payload["terms"].keys
    assert_nil payload["terms"]["amount"]
    assert_nil payload["terms"]["currency"]
    assert_nil payload["terms"]["due_date"]
    assert_nil payload["terms"]["sla_extension_days"]
  end

  def test_http_failure_is_logged_and_never_raises
    FakeHttp.response = response(Net::HTTPInternalServerError, "500", "down")
    logger = RecordingLogger.new

    delivered = RecognitionWebhook.deliver(
      { "event" => "proposal_passed" },
      url: "https://example.test/api/webhook/loomio",
      logger: logger,
      http: FakeHttp
    )

    refute delivered
    assert_equal 1, logger.warnings.length
    assert_includes logger.warnings.last, "status=500"
  end

  def test_connection_error_is_logged_and_never_raises
    broken_http = Class.new do
      def self.start(_host, _port, **_options)
        raise Errno::ECONNREFUSED, "connection refused"
      end
    end
    logger = RecordingLogger.new

    delivered = RecognitionWebhook.deliver(
      { "event" => "proposal_passed" },
      url: "http://127.0.0.1:5010/api/webhook/loomio",
      logger: logger,
      http: broken_http
    )

    refute delivered
    assert_includes logger.warnings.last, "Errno::ECONNREFUSED"
  end

  def test_missing_url_does_not_open_a_connection
    delivered = RecognitionWebhook.deliver(
      { "event" => "proposal_passed" },
      url: "",
      logger: RecordingLogger.new,
      http: Class.new do
        def self.start(*)
          raise "must not be called"
        end
      end
    )

    refute delivered
  end

  private

  def response(klass, code, body)
    response = klass.new("1.1", code, "response")
    response.instance_variable_set(:@body, body)
    response.instance_variable_set(:@read, true)
    response
  end
end
