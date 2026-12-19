class Api::V1::RecognitionStatementsController < Api::V1::RestfulController
  before_action :require_current_user
  before_action :load_discussion
  before_action :authorize_party!

  # POST /api/v1/discussions/:discussion_id/recognition/narratives
  def create_narrative
    return render_phase_closed unless deep_listening?

    create_statement(kind: "narrative", target_id: nil)
  end

  # POST /api/v1/discussions/:discussion_id/recognition/reflections
  # The caller supplies target_id for the narrative being summarised. This
  # endpoint always writes kind "reflection"; a rebuttal is still a reflection
  # in kind, but is not an accurate summary and should not be confirmed.
  def create_reflection
    return render_phase_closed unless deep_listening?

    target_id = statement_input[:target_id].presence
    target = @discussion.recognition_statements.narratives.find_by(id: target_id)
    unless target
      return render json: { error: "target_id must identify a narrative in this discussion" }, status: :unprocessable_entity
    end

    create_statement(kind: "reflection", target_id: target.id)
  end

  # POST /api/v1/discussions/:discussion_id/recognition/reflections/:reflection_id/confirm
  def confirm_reflection
    return render_phase_closed unless deep_listening?

    reflection = @discussion.recognition_statements.reflective_summaries.find(params[:reflection_id])
    return render json: { error: "Reflection has already been confirmed" }, status: :unprocessable_entity if reflection.confirmed_at

    confirmed = false
    @discussion.with_lock do
      reflection.reload
      gate = RecognitionGate.new(@discussion.case_stage)
      statements = @discussion.recognition_statements.reload.map(&:gate_attributes)
      if gate.can_confirm?(reflection.gate_attributes, statements, actor_id: current_user.id)
        reflection.confirm_by!(current_user)
        @discussion.advance_to_discernment_proposals!
        confirmed = true
      end
    end

    return render json: { error: "Only the narrative author can confirm a reflection" }, status: :forbidden unless confirmed

    render_statement(reflection.reload, status: :ok)
  end

  private

  def load_discussion
    @discussion = Discussion.find(params[:discussion_id])
  end

  def authorize_party!
    raise CanCan::AccessDenied unless current_user.can?(:show, @discussion)

    member = @discussion.author_id == current_user.id || @discussion.topic.members_include?(current_user)
    raise CanCan::AccessDenied unless member
  end

  def deep_listening?
    @discussion.case_stage == RecognitionGate::STAGE_DEEP_LISTENING
  end

  def render_phase_closed
    render json: { error: "The deep-listening phase is closed" }, status: :conflict
  end

  def create_statement(kind:, target_id:)
    statement = @discussion.recognition_statements.new(
      user: current_user,
      kind: kind,
      target_id: target_id,
      body: statement_input[:body].to_s
    )

    if statement.save
      render_statement(statement, status: :created)
    else
      render json: { errors: statement.errors.to_hash(true) }, status: :unprocessable_entity
    end
  end

  # Only the two known fields reach the model. This avoids permitting the
  # surrounding route params under Loomio's action_on_unpermitted_parameters
  # setting while still accepting either a flat or a wrapped JSON body.
  def statement_input
    @statement_input ||= begin
      source = params[:recognition_statement].presence || params
      { body: source[:body], target_id: source[:target_id] }.with_indifferent_access
    end
  end

  def render_statement(statement, status:)
    render json: {
      recognition_statement: {
        id: statement.id,
        discussion_id: statement.discussion_id,
        user_id: statement.user_id,
        kind: statement.kind,
        target_id: statement.target_id,
        body: statement.body,
        confirmed_at: statement.confirmed_at&.iso8601,
        confirmed_by_id: statement.confirmed_by_id,
        created_at: statement.created_at&.iso8601,
        updated_at: statement.updated_at&.iso8601
      },
      case_stage: @discussion.reload.case_stage
    }, status: status
  end
end
