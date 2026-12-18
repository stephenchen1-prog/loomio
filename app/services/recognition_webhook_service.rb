class RecognitionWebhookService
  # Loomio closes a proposal through PollService.close / PollService.expire, and
  # Poll's after_update_commit callback calls this only when closed_at changed.
  # "Passed" here means every cast ballot went to an option with the agree
  # icon (Unity/Agree or an equivalent positive option), with at least one vote.
  def self.proposal_passed!(poll)
    return false if ENV["DOCASSEMBLE_WEBHOOK_URL"].to_s.strip.empty?
    return false unless unanimous_agreement?(poll)

    payload = RecognitionWebhook.proposal_passed_payload(
      discussion_id: discussion_id_for(poll),
      title: poll.title,
      terms: terms_for(poll),
      passed_at: poll.closed_at || Time.current
    )
    RecognitionWebhook.deliver(payload, logger: Rails.logger)
  rescue StandardError => e
    Rails.logger.warn("recognition webhook failed for poll #{poll&.id}: #{e.class}: #{e.message}")
    false
  end

  def self.unanimous_agreement?(poll)
    RecognitionWebhook.unanimous_agreement?(
      poll_type: poll.poll_type,
      closed: poll.closed?,
      cast_count: poll.vote_count_cast,
      none_count: poll.vote_count_none_of_the_above,
      results: poll.results
    )
  end

  def self.discussion_id_for(poll)
    topicable = poll.topic&.topicable
    topicable.is_a?(Discussion) ? topicable.id : nil
  end

  # Documented poll-field mapping. Loomio has no native financial term fields;
  # numeric terms come from the poll's existing JSONB custom_fields, while the
  # narrative summary comes from the proposal details (or its title if blank).
  # due_date falls back to the proposal's closing date when no explicit value is
  # stored. Missing values stay null rather than being invented.
  def self.terms_for(poll)
    fields = poll.custom_fields || {}
    summary = poll.details.to_s.gsub(/<[^>]+>/, " ").squish
    summary = poll.title.to_s if summary.blank?

    {
      summary: summary,
      amount: fields["amount"],
      currency: fields["currency"],
      due_date: fields["due_date"].presence || poll.closing_at&.to_date&.iso8601,
      sla_extension_days: fields["sla_extension_days"]
    }
  end
end
