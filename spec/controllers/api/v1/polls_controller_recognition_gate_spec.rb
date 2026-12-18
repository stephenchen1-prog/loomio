require "rails_helper"

RSpec.describe Api::V1::PollsController, type: :controller do
  let(:discussion) { discussions(:discussion) }
  let(:group) { groups(:group) }
  let(:admin) { users(:admin) }

  before do
    thread_count = Topic.where(group_id: group.id_and_subgroup_ids).count
    group.update!(subscription: Subscription.create!(owner: admin, max_threads: thread_count))
  end

  def sign_in_as(user)
    Current.reset
    session_record = user.sessions.create!(user_agent: "rspec", ip_address: "127.0.0.1")
    cookies.signed[:session_id] = session_record.id
    Current.session = session_record
  end

  after { Current.reset }

  it "rejects a poll in a deep-listening discussion with the locked error" do
    sign_in_as(admin)

    expect do
      post :create, params: {
        poll: {
          topic_id: discussion.topic_id,
          group_id: group.id,
          poll_type: "proposal",
          title: "Release the payment",
          details: "Pay the first instalment.",
          options: %w[agree abstain disagree],
          closing_at: 3.days.from_now
        }
      }, format: :json
    end.not_to change(Poll, :count)

    expect(response).to have_http_status(:forbidden)
    expect(JSON.parse(response.body)).to eq("error" => RecognitionGate::PROPOSAL_LOCKED_MESSAGE)
  end
end
