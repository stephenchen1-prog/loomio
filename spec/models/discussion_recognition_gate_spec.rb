require "rails_helper"

RSpec.describe Discussion, type: :model do
  let(:discussion) { discussions(:discussion) }
  let(:alice) { users(:admin) }
  let(:bob) { users(:member) }

  def post_narrative(user, body)
    discussion.recognition_statements.create!(user: user, kind: "narrative", body: body)
  end

  def reflect_on(user, narrative)
    discussion.recognition_statements.create!(
      user: user,
      kind: "reflection",
      target: narrative,
      body: "What I heard was: #{narrative.body}"
    )
  end

  it "starts in deep listening and locks proposal creation" do
    expect(discussion.case_stage).to eq("deep_listening")
    expect(discussion.can_create_proposal?).to be(false)
  end

  it "allows only the narrative author to confirm a reflection" do
    narrative = post_narrative(alice, "I need the payment spread across two months.")
    reflection = reflect_on(bob, narrative)

    expect(reflection.confirmable_by?(bob)).to be(false)
    expect(reflection.confirmable_by?(alice)).to be(true)
    expect(reflection.confirm_by!(bob)).to be(false)
    expect(reflection.reload.confirmed_at).to be_nil
  end

  it "advances only after both parties confirm the other's reflection" do
    narrative_a = post_narrative(alice, "I need the payment spread across two months.")
    reflection_b = reflect_on(bob, narrative_a)
    reflection_b.confirm_by!(alice)
    expect(discussion.advance_to_discernment_proposals!).to be(false)

    narrative_b = post_narrative(bob, "I need certainty about the final amount.")
    reflection_a = reflect_on(alice, narrative_b)
    expect(discussion.advance_to_discernment_proposals!).to be(false)

    reflection_a.confirm_by!(bob)
    expect(discussion.advance_to_discernment_proposals!).to be(true)
    expect(discussion.reload.case_stage).to eq("discernment_proposals")
    expect(discussion.can_create_proposal?).to be(true)
  end

  it "rejects skipped and reversed transitions" do
    expect(discussion.update(case_stage: "legal_crystallization")).to be(false)
    expect(discussion.errors[:case_stage]).not_to be_empty

    expect(discussion.update(case_stage: "discernment_proposals")).to be(false)
    expect(discussion.errors[:case_stage]).not_to be_empty
  end

  it "does not let a reflection author confirm their own summary" do
    narrative = post_narrative(alice, "I need a clear payment date.")
    reflection = reflect_on(bob, narrative)

    expect(reflection.confirm_by!(bob)).to be(false)
    expect(reflection.reload.confirmed_by_id).to be_nil
  end
end
