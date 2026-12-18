# frozen_string_literal: true

require "json"
require "net/http"
require "time"
require "uri"

# Builds and delivers the proposal-passed payload without Rails dependencies.
# Delivery is best-effort: every failure is logged and reported as false so a
# closing proposal is never rolled back or blocked by this integration.
class RecognitionWebhook
  EVENT = "proposal_passed"
  DEFAULT_TIMEOUT_SECONDS = 2
  TERM_KEYS = %w[summary amount currency due_date sla_extension_days].freeze

  def self.proposal_passed_payload(discussion_id:, title:, terms:, passed_at: nil)
    terms = terms.to_h
    {
      "event" => EVENT,
      "discussion_id" => discussion_id,
      "title" => title,
      "terms" => TERM_KEYS.each_with_object({}) do |key, mapped|
        mapped[key] = terms[key] || terms[key.to_sym]
      end,
      "passed_at" => iso8601(passed_at)
    }
  end

  # "Passed" means every cast ballot chose an option with Loomio's agree icon,
  # with at least one cast ballot and no "none of the above" response. Uncast
  # voters are allowed; the rule is 100% of votes cast, not 100% of members.
  def self.unanimous_agreement?(poll_type:, closed:, cast_count:, none_count:, results:)
    return false unless poll_type.to_s == "proposal" && closed
    return false if none_count.to_i.positive?

    cast_count = cast_count.to_i
    return false if cast_count.zero?

    option_rows = Array(results).select { |row| value(row, :id).to_i.positive? }
    agree_rows = option_rows.select { |row| value(row, :icon).to_s == "agree" }
    return false if agree_rows.empty?
    return false unless agree_rows.sum { |row| value(row, :vote_count).to_i } == cast_count

    option_rows.reject { |row| value(row, :icon).to_s == "agree" }.all? do |row|
      value(row, :vote_count).to_i.zero?
    end
  end

  def self.deliver(payload, url: ENV["DOCASSEMBLE_WEBHOOK_URL"], logger: nil,
                   http: Net::HTTP, timeout_seconds: DEFAULT_TIMEOUT_SECONDS)
    url = url.to_s.strip
    return false if url.empty?

    uri = URI.parse(url)
    raise URI::InvalidURIError, "webhook URL must use http or https" unless %w[http https].include?(uri.scheme) && uri.host

    request = Net::HTTP::Post.new(uri.request_uri)
    request["Content-Type"] = "application/json; charset=utf-8"
    request["Accept"] = "application/json"
    request.body = JSON.generate(payload)

    response = http.start(
      uri.host,
      uri.port,
      use_ssl: uri.scheme == "https",
      open_timeout: timeout_seconds,
      read_timeout: timeout_seconds
    ) do |connection|
      connection.request(request)
    end

    unless response.is_a?(Net::HTTPSuccess)
      log(logger, "recognition webhook failed: status=#{response.code} body=#{response.body}")
      return false
    end

    true
  rescue StandardError => e
    log(logger, "recognition webhook failed: #{e.class}: #{e.message}")
    false
  end

  def self.iso8601(value)
    time = value.respond_to?(:utc) ? value : Time.parse(value.to_s)
    time.utc.iso8601
  rescue ArgumentError
    Time.now.utc.iso8601
  end

  def self.value(row, key)
    if row.respond_to?(:key?)
      return row[key] if row.key?(key)
      return row[key.to_s] if row.key?(key.to_s)

      nil
    else
      row.public_send(key)
    end
  end

  def self.log(logger, message)
    if logger
      logger.warn(message)
    else
      warn(message)
    end
  rescue StandardError
    nil
  end
  private_class_method :log
end
