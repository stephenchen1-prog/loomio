# frozen_string_literal: true

# Recognition gate rules for a financial proposal case.
#
# This file is intentionally plain Ruby: it has no Rails, ActiveSupport, or
# database dependency so the stage rules can be exercised without booting
# Loomio. The Rails model and controller supply persisted records as hashes.
class RecognitionGate
  STAGES = %w[deep_listening discernment_proposals legal_crystallization].freeze
  STAGE_DEEP_LISTENING = STAGES[0]
  STAGE_DISCERNMENT_PROPOSALS = STAGES[1]
  STAGE_LEGAL_CRYSTALLIZATION = STAGES[2]
  PROPOSAL_LOCKED_MESSAGE = "Proposals are locked until mutual recognition is verified"

  # Quaker consent language for Loomio's built-in proposal options. Stance
  # semantics stay unchanged; these are presentation labels only.
  QUAKER_LABELS = {
    "agree" => "Unity/Agree",
    "abstain" => "Stand Aside",
    "disagree" => "Concern (Needs Refinement)"
  }.freeze

  class InvalidTransition < StandardError; end

  class ProposalLocked < StandardError
    def initialize(message = PROPOSAL_LOCKED_MESSAGE)
      super(message)
    end
  end

  attr_reader :case_stage

  def initialize(case_stage = STAGE_DEEP_LISTENING)
    stage = case_stage.to_s
    raise ArgumentError, "unknown case stage: #{stage.inspect}" unless STAGES.include?(stage)

    @case_stage = stage
  end

  # A proposal may only be created after the deep-listening stage.
  def can_create_proposal?
    @case_stage != STAGE_DEEP_LISTENING
  end

  def next_stage
    index = STAGES.index(@case_stage)
    index && STAGES[index + 1]
  end

  def can_transition_to?(target)
    next_stage == target.to_s
  end

  # Stages are linear and cannot be skipped or reversed.
  def transition_to!(target)
    target = target.to_s
    raise InvalidTransition, "#{@case_stage} cannot transition to #{target}" unless can_transition_to?(target)

    @case_stage = target
  end

  # Advances out of deep listening once two parties have each posted a
  # narrative and confirmed a reflection the other party wrote about it.
  # Returns the stage after considering the supplied statements.
  def advance_after_confirmations!(statements)
    return @case_stage unless @case_stage == STAGE_DEEP_LISTENING
    return @case_stage unless mutual_recognition_complete?(statements)

    @case_stage = STAGE_DISCERNMENT_PROPOSALS
  end

  def mutual_recognition_complete?(statements)
    statements = Array(statements)
    narratives = statements.select { |statement| statement_value(statement, :kind).to_s == "narrative" }
    reflections = statements.select { |statement| statement_value(statement, :kind).to_s == "reflection" }
    parties = narratives.map { |narrative| statement_value(narrative, :user_id) }.compact.uniq
    return false if parties.length < 2

    parties.combination(2).any? do |first_party, second_party|
      mutual_pair?(first_party, second_party, narratives, reflections) &&
        mutual_pair?(second_party, first_party, narratives, reflections)
    end
  end

  # Only the author of the narrative being reflected on can confirm that
  # reflection. A reflection author can never confirm their own summary.
  def can_confirm?(reflection, statements, actor_id:)
    return false unless statement_value(reflection, :kind).to_s == "reflection"
    return false if confirmed?(reflection)
    return false if same_id?(statement_value(reflection, :user_id), actor_id)

    target_id = statement_value(reflection, :target_id)
    narrative = Array(statements).find do |statement|
      statement_value(statement, :kind).to_s == "narrative" &&
        same_id?(statement_value(statement, :id), target_id)
    end
    return false unless narrative
    return false unless same_id?(statement_value(narrative, :user_id), actor_id)

    true
  end

  def self.quaker_label_for(option_name)
    QUAKER_LABELS[option_name.to_s.strip.downcase]
  end

  private

  def mutual_pair?(narrator_id, reflector_id, narratives, reflections)
    narrative = narratives.find { |candidate| same_id?(statement_value(candidate, :user_id), narrator_id) }
    return false unless narrative

    narrative_id = statement_value(narrative, :id)
    reflections.any? do |reflection|
      same_id?(statement_value(reflection, :user_id), reflector_id) &&
        same_id?(statement_value(reflection, :target_id), narrative_id) &&
        confirmed?(reflection) &&
        same_id?(statement_value(reflection, :confirmed_by_id), narrator_id)
    end
  end

  def confirmed?(statement)
    value = statement_value(statement, :confirmed_at)
    !value.nil? && !value.to_s.empty?
  end

  def same_id?(left, right)
    !left.nil? && !right.nil? && left.to_s == right.to_s
  end

  def statement_value(statement, key)
    if statement.respond_to?(:key?)
      return statement[key] if statement.key?(key)
      return statement[key.to_s] if statement.key?(key.to_s)

      nil
    else
      statement.public_send(key)
    end
  end
end
