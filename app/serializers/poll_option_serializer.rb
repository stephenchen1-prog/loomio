class PollOptionSerializer < ApplicationSerializer
  attributes :id,
             :poll_id,
             :name,
             :priority,
             :color,
             :icon,
             :meaning,
             :prompt,
             :test_operator,
             :test_percent,
             :test_against,
             :translation_id

  has_one :translation, serializer: TranslationSerializer, root: :translations

  # Quaker consent language is a presentation mapping for proposal polls that
  # belong to a discussion. The stored option name and all stance semantics stay
  # unchanged, and i18n-formatted options keep their translated labels.
  def name
    return object.name unless quaker_consent_labels?

    RecognitionGate.quaker_label_for(object.name) || object.name
  end

  private

  def quaker_consent_labels?
    poll&.poll_type == "proposal" &&
      poll.poll_option_name_format != "i18n" &&
      poll.topic&.topicable.is_a?(Discussion)
  end
end
