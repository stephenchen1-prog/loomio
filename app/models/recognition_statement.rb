class RecognitionStatement < ApplicationRecord
  KINDS = %w[narrative reflection].freeze

  belongs_to :discussion
  belongs_to :user
  belongs_to :target, class_name: "RecognitionStatement", optional: true
  belongs_to :confirmed_by, class_name: "User", optional: true

  validates :kind, inclusion: { in: KINDS }
  validates :body, presence: true
  validate :narrative_has_no_target
  validate :reflection_targets_a_narrative_in_the_same_discussion
  validate :reflection_comes_from_the_other_party
  validate :confirmation_matches_the_narrative_author

  scope :narratives, -> { where(kind: "narrative") }
  scope :reflective_summaries, -> { where(kind: "reflection") }

  def narrative?
    kind == "narrative"
  end

  def reflection?
    kind == "reflection"
  end

  # A reflection can be confirmed only by the author of the narrative it
  # summarises, never by the reflection's own author.
  def confirmable_by?(actor)
    reflection? &&
      target.present? &&
      confirmed_at.nil? &&
      target.user_id == actor.id
  end

  def confirm_by!(actor)
    return false unless confirmable_by?(actor)

    update!(confirmed_at: Time.current, confirmed_by_id: actor.id)
    true
  end

  # Plain data for the Rails-free RecognitionGate state machine.
  def gate_attributes
    {
      id: id,
      user_id: user_id,
      kind: kind,
      target_id: target_id,
      confirmed_at: confirmed_at,
      confirmed_by_id: confirmed_by_id
    }
  end

  private

  def narrative_has_no_target
    return unless narrative?

    errors.add(:target_id, :invalid) if target_id.present?
  end

  def reflection_targets_a_narrative_in_the_same_discussion
    return unless reflection?

    errors.add(:target, :blank) unless target
    return unless target

    errors.add(:target, :invalid) unless target.narrative? && target.discussion_id == discussion_id
  end

  def reflection_comes_from_the_other_party
    return unless reflection? && target

    errors.add(:user_id, :invalid) if target.user_id == user_id
  end

  def confirmation_matches_the_narrative_author
    return if confirmed_at.nil? && confirmed_by_id.nil?
    return errors.add(:base, "A narrative cannot be confirmed") if narrative?

    errors.add(:confirmed_at, :blank) if confirmed_at.nil?
    errors.add(:confirmed_by_id, :blank) if confirmed_by_id.nil?
    return unless target && confirmed_by_id

    errors.add(:confirmed_by_id, :invalid) unless confirmed_by_id == target.user_id
  end
end
