# frozen_string_literal: true

require "minitest/autorun"
require_relative "../lib/recognition_gate"

class RecognitionGateTest < Minitest::Test
  def setup
    @narrative_a = { id: 10, user_id: 1, kind: "narrative", target_id: nil, confirmed_at: nil, confirmed_by_id: nil }
    @narrative_b = { id: 20, user_id: 2, kind: "narrative", target_id: nil, confirmed_at: nil, confirmed_by_id: nil }
    @reflection_by_b = { id: 11, user_id: 2, kind: "reflection", target_id: 10, confirmed_at: "2026-12-18T10:00:00Z", confirmed_by_id: 1 }
    @reflection_by_a = { id: 21, user_id: 1, kind: "reflection", target_id: 20, confirmed_at: "2026-12-18T10:05:00Z", confirmed_by_id: 2 }
  end

  def test_proposals_are_locked_only_during_deep_listening
    assert_equal false, RecognitionGate.new("deep_listening").can_create_proposal?
    assert_equal true, RecognitionGate.new("discernment_proposals").can_create_proposal?
    assert_equal true, RecognitionGate.new("legal_crystallization").can_create_proposal?
  end

  def test_only_adjacent_forward_transitions_are_allowed
    gate = RecognitionGate.new("deep_listening")

    assert gate.can_transition_to?("discernment_proposals")
    refute gate.can_transition_to?("legal_crystallization")
    assert_equal "discernment_proposals", gate.transition_to!("discernment_proposals")
    assert gate.can_transition_to?("legal_crystallization")
    refute gate.can_transition_to?("deep_listening")
    assert_raises(RecognitionGate::InvalidTransition) { gate.transition_to!("deep_listening") }
    gate.transition_to!("legal_crystallization")
    assert_nil gate.next_stage
  end

  def test_unknown_stage_is_rejected
    assert_raises(ArgumentError) { RecognitionGate.new("debating") }
  end

  def test_only_the_narrative_author_can_confirm_a_reflection
    gate = RecognitionGate.new("deep_listening")
    reflection = @reflection_by_b.merge(confirmed_at: nil, confirmed_by_id: nil)
    statements = [@narrative_a, reflection]

    assert gate.can_confirm?(reflection, statements, actor_id: 1)
    refute gate.can_confirm?(reflection, statements, actor_id: 2)
    refute gate.can_confirm?(reflection, statements, actor_id: 3)
  end

  def test_confirmation_requires_an_unconfirmed_reflection_targeting_a_narrative
    gate = RecognitionGate.new("deep_listening")
    confirmed_reflection = @reflection_by_b.merge(confirmed_at: "2026-12-18T10:00:00Z")
    wrong_target = @reflection_by_b.merge(target_id: 999)
    narrative_itself = @narrative_a.merge(kind: "narrative")

    refute gate.can_confirm?(confirmed_reflection, [@narrative_a, confirmed_reflection], actor_id: 1)
    refute gate.can_confirm?(wrong_target, [@narrative_a, wrong_target], actor_id: 1)
    refute gate.can_confirm?(narrative_itself, [@narrative_a, narrative_itself], actor_id: 1)
  end

  def test_one_sided_confirmation_does_not_advance
    gate = RecognitionGate.new("deep_listening")
    statements = [@narrative_a, @narrative_b, @reflection_by_b]

    refute gate.mutual_recognition_complete?(statements)
    assert_equal "deep_listening", gate.advance_after_confirmations!(statements)
  end

  def test_wrong_confirmer_or_unconfirmed_reflection_does_not_advance
    gate = RecognitionGate.new("deep_listening")
    wrong_confirmer = @reflection_by_b.merge(confirmed_by_id: 2)
    unconfirmed = @reflection_by_b.merge(confirmed_at: nil, confirmed_by_id: nil)

    refute gate.mutual_recognition_complete?([@narrative_a, @narrative_b, wrong_confirmer, @reflection_by_a])
    refute gate.mutual_recognition_complete?([@narrative_a, @narrative_b, unconfirmed, @reflection_by_a])
    refute gate.mutual_recognition_complete?([@narrative_a, @reflection_by_b, @reflection_by_a])
  end

  def test_mutual_confirmation_advances_to_discernment
    gate = RecognitionGate.new("deep_listening")
    statements = [@narrative_a, @narrative_b, @reflection_by_b, @reflection_by_a]

    assert gate.mutual_recognition_complete?(statements)
    assert_equal "discernment_proposals", gate.advance_after_confirmations!(statements)
  end

  def test_already_advanced_gate_is_not_moved_by_statements
    gate = RecognitionGate.new("legal_crystallization")
    statements = [@narrative_a, @narrative_b, @reflection_by_b, @reflection_by_a]

    assert_equal "legal_crystallization", gate.advance_after_confirmations!(statements)
  end

  def test_stage_lookup_accepts_string_keyed_hashes
    gate = RecognitionGate.new("deep_listening")
    statements = [
      { "id" => 1, "user_id" => 1, "kind" => "narrative" },
      { "id" => 2, "user_id" => 2, "kind" => "reflection", "target_id" => 1,
        "confirmed_at" => "2026-12-18T10:00:00Z", "confirmed_by_id" => 1 },
      { "id" => 3, "user_id" => 2, "kind" => "narrative" },
      { "id" => 4, "user_id" => 1, "kind" => "reflection", "target_id" => 3,
        "confirmed_at" => "2026-12-18T10:00:00Z", "confirmed_by_id" => 2 }
    ]

    assert gate.mutual_recognition_complete?(statements)
  end

  def test_quaker_labels_are_presentation_mappings_only
    assert_equal "Unity/Agree", RecognitionGate.quaker_label_for("Agree")
    assert_equal "Stand Aside", RecognitionGate.quaker_label_for("abstain")
    assert_equal "Concern (Needs Refinement)", RecognitionGate.quaker_label_for(" DISAGREE ")
    assert_nil RecognitionGate.quaker_label_for("Block")
  end
end
