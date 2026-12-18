require "rails_helper"

RSpec.describe Api::V1::RecognitionStatementsController, type: :controller do
  let(:discussion) { discussions(:discussion) }
  let(:alice) { users(:admin) }
  let(:bob) { users(:member) }

  def sign_in_as(user)
    Current.reset
    session_record = user.sessions.create!(user_agent: "rspec", ip_address: "127.0.0.1")
    cookies.signed[:session_id] = session_record.id
    Current.session = session_record
  end

  after { Current.reset }

  it "supports the reflective verification loop and advances after mutual confirmation" do
    sign_in_as(alice)
    post :create_narrative, params: { discussion_id: discussion.id, body: "I need the payment spread across two months." }
    expect(response).to have_http_status(:created)
    narrative = JSON.parse(response.body).fetch("recognition_statement")

    sign_in_as(bob)
    post :create_reflection, params: {
      discussion_id: discussion.id,
      target_id: narrative.fetch("id"),
      body: "I heard that you need the payment spread across two months."
    }
    expect(response).to have_http_status(:created)
    reflection = JSON.parse(response.body).fetch("recognition_statement")

    post :confirm_reflection, params: { discussion_id: discussion.id, reflection_id: reflection.fetch("id") }
    expect(response).to have_http_status(:forbidden)

    sign_in_as(alice)
    post :confirm_reflection, params: { discussion_id: discussion.id, reflection_id: reflection.fetch("id") }
    expect(response).to have_http_status(:ok)
    expect(JSON.parse(response.body).fetch("case_stage")).to eq("deep_listening")

    sign_in_as(bob)
    post :create_narrative, params: { discussion_id: discussion.id, body: "I need certainty about the final amount." }
    expect(response).to have_http_status(:created)
    second_narrative = JSON.parse(response.body).fetch("recognition_statement")

    sign_in_as(alice)
    post :create_reflection, params: {
      discussion_id: discussion.id,
      target_id: second_narrative.fetch("id"),
      body: "I heard that you need certainty about the final amount."
    }
    second_reflection = JSON.parse(response.body).fetch("recognition_statement")

    sign_in_as(bob)
    post :confirm_reflection, params: { discussion_id: discussion.id, reflection_id: second_reflection.fetch("id") }
    expect(response).to have_http_status(:ok)
    expect(JSON.parse(response.body).fetch("case_stage")).to eq("discernment_proposals")
  end

  it "rejects a reflection that does not target a narrative in the discussion" do
    sign_in_as(alice)
    post :create_reflection, params: {
      discussion_id: discussion.id,
      target_id: 0,
      body: "A reflection with no narrative target."
    }
    expect(response).to have_http_status(:unprocessable_entity)
  end
end
