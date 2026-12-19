# Recognition Gate

This branch, `recognition-gate`, adds a two-party reflective-verification
phase to Loomio discussions. A discussion starts in `deep_listening`; proposals
(conservatively, any poll attached to the discussion) are locked until both
parties have written a narrative, written a summary of the other side's
narrative, and confirmed that summary is accurate.

The listening pattern and the consent vocabulary are adapted, with respect,
from the practice of Friends (Quaker) meetings. This is a software feature, not
a Quaker process, not a clearness committee, and it is not affiliated with or
endorsed by any Friends body. The word `Concern` is left to its meaning in
Quaker business practice and is not used as a product label.

## Summary of changes

- New migration adds a `case_stage` column to `discussions` and a
  `recognition_statements` table for narratives, reflective summaries and their
  confirmations.
- A Rails-free state machine (`lib/recognition_gate.rb`) owns the three stages
  and the permission to create proposals.
- Three authenticated API endpoints let participants post narratives, post
  reflective summaries, and confirm a summary.
- Proposal creation through `PollService.create` is blocked during
  `deep_listening` with a `403`; both the browser API and the user API are
  covered because the guard lives in the service.
- Proposal option labels are mapped for presentation (no change to stored
  votes or tallies).
- A closed unanimously-agreed proposal can post a `proposal_passed` webhook.

## Migration

`db/migrate/20261220000000_add_recognition_gate.rb`
(`AddRecognitionGate`)

- Adds `discussions.case_stage`, a `NOT NULL` string defaulting to
  `deep_listening`, with a check constraint for the three stages.
- Creates `recognition_statements` with:
  `discussion_id`, `user_id`, `kind`, nullable `target_id`, `body`,
  `confirmed_at`, and `confirmed_by_id`.
- Adds indexes for the discussion, author, target, and confirmer references;
  foreign keys for the discussion, author, and confirmer; and check constraints
  for kind/target/confirmation consistency.

The schema is also reflected in `db/schema.rb`. That file was updated by hand
to match the migration; run `bin/rails db:migrate` in a working Rails
environment and let Rails regenerate it if you want an exact dump.

## Model and state machine

The stage rules live in `lib/recognition_gate.rb`, a plain-Ruby class with no
Rails, ActiveSupport, or database dependency. It owns:

- the linear stages `deep_listening` → `discernment_proposals` →
  `legal_crystallization` (no skipping, no reversal);
- `can_create_proposal?`;
- `can_confirm?` for a reflection (only the target narrative's author can
  confirm, the reflection must be unconfirmed, and its author must be the
  other party);
- `advance_after_confirmations!`, which enters `discernment_proposals` after
  both directions have been confirmed;
- the consent presentation mapping adapted from Friends' practice.

`RecognitionStatement` stores narratives and reflections. It validates kind,
requires a narrative target for reflections, rejects self-reflection, and
ensures a confirmation is made by the narrative author. `confirm_by!` is the
persisted confirmation mechanism. `Discussion` adds `case_stage`, associations,
the stage transition validation, `can_create_proposal?`,
`advance_to_discernment_proposals!`, and `advance_to_legal_crystallization!`.

A discussion defaults to `deep_listening`. Its model validation also prevents
a direct `case_stage` update from skipping a stage or entering
`discernment_proposals` without the required confirmations. A mutual pair of
distinct narrative authors is enough to satisfy the pure gate; the prototype
does not add a separate party table. For the intended two-party case this is
exactly "both parties".

## Recognition endpoints

All endpoints are under the existing authenticated API v1 (`current_user` is
resolved by Loomio). The caller must be able to see the discussion and be its
author or a member of its topic. Requests accept top-level parameters or a
`recognition_statement` wrapper.

| Method | Path | Purpose |
| --- | --- | --- |
| `POST` | `/api/v1/discussions/:discussion_id/recognition/narratives` | Post an Impact & Needs Narrative (`kind: narrative`). Body: `{ "body": "..." }`. |
| `POST` | `/api/v1/discussions/:discussion_id/recognition/reflections` | Post a Reflective Summary (`kind: reflection`). Body: `{ "body": "...", "target_id": <narrative id> }`. |
| `POST` | `/api/v1/discussions/:discussion_id/recognition/reflections/:reflection_id/confirm` | The narrative author confirms that the reflection is accurate. No body. |

The reflection endpoint only accepts `kind = reflection` by construction and
the model validates the kind. A rebuttal is still a reflection in kind, so the
loop relies on the narrative author refusing to confirm an inaccurate summary.
The reflection must point at a narrative in the same discussion, and its author
must differ from the narrative author.

A successful create returns `201` with the statement and current
`case_stage`. Confirmation returns `200`. A non-author confirmation attempt
returns `403`:

```json
{"error":"Only the narrative author can confirm a reflection"}
```

After the last required confirmation, the confirm response reports
`discernment_proposals`. Once the phase has advanced, these three endpoints
return `409` with `{"error":"The deep-listening phase is closed"}` rather than
accepting more phase activity.

## Proposal gate

The shared creation path is `PollService.create`, used by the browser API
(`Api::V1::PollsController`) and the user/server API
(`Api::User0::PollsController`, also mounted under `/b2`). Before saving a poll,
the service checks the discussion behind `poll.topic.topicable`. If it is a
discussion in `deep_listening`, it raises
`RecognitionGate::ProposalLocked`.

`Api::V1::SnorlaxBase` (the shared API base controller) rescues that exception
and returns exactly:

```http
HTTP/1.1 403 Forbidden
Content-Type: application/json

{"error":"Proposals are locked until mutual recognition is verified"}
```

The guard is in the service rather than one controller, so both API surfaces
hit it. Polls not attached to a discussion, and discussions after the gate
opens, are unaffected. All poll types in a gated discussion are conservatively
blocked while the case is in deep listening.

## Consent labels

`RecognitionGate::QUAKER_LABELS` maps Loomio's proposal option names to
presentation labels. `Concern` is intentionally not used for the third option
so the term keeps its meaning in Quaker business practice:

| Loomio option | Display label |
| --- | --- |
| `agree` / `Agree` | `Unity/Agree` |
| `abstain` / `Abstain` | `Stand Aside` |
| `disagree` / `Disagree` | `Needs Refinement` |

`PollOptionSerializer`, `PollSerializer#results`, and
`PollSerializer#poll_option_names` apply the mapping only when:

- the poll is `poll_type: proposal`;
- it belongs to a discussion; and
- the poll option name format is not `i18n`.

Stored option names, stance choices, and tallying are unchanged. Other option
names (for example `Block`) pass through. No Vue code or translation catalogs
were changed; the API surfaces the new labels to the existing poll UI. This is
intentionally a presenter/serializer mapping rather than a stance-model change.

## Passed-proposal webhook

`ENV["DOCASSEMBLE_WEBHOOK_URL"]` (for example
`http://127.0.0.1:5010/api/webhook/loomio`) configures the destination. If it
is unset no delivery is attempted.

Loomio's existing webhook delivery is tied to a group-configured `Chatbot`
and its `event_kinds` (the `Clients::Webhook` / `ChatbotService` path). This
prototype keeps that mechanism untouched and adds the dedicated Docassemble
delivery requested here.

This checkout has poll-closing events but no existing `poll_passed` event. The
implementation therefore uses the real close points in `PollService`:
`PollService.close` (manual close) and `PollService.expire` (deadline), both of
which update `closed_at` and pass through `PollService.do_closing_work`.
`Poll` has an `after_update_commit` callback that fires only when
`closed_at` changes on a proposal; it calls
`RecognitionWebhookService.proposal_passed!`.

"Reached 100% agreement" is defined here as:

- the poll is a proposal and is closed;
- at least one vote was cast;
- there is no "none of the above" choice; and
- every cast vote chose an option with Loomio's `agree` icon, with any other
  option receiving zero votes.

Uncast eligible voters do not prevent the event; it is 100% of votes cast, not
100% of members. Loomio's vote-share/test thresholds are not consulted.

The payload is built by the Rails-free `lib/recognition_webhook.rb` and sent
with Ruby stdlib `Net::HTTP` (POST, JSON, 2-second open/read timeout). The
callback is after commit and every error is rescued and logged with
`Rails.logger.warn`; a failure returns `false` and cannot roll back or change
the poll result. The call is synchronous after commit, so it can add up to the
short timeout to the request that closes the poll, but not block persistence
or the recorded result.

Payload shape:

```json
{
  "event": "proposal_passed",
  "discussion_id": 42,
  "title": "Fund the mediation",
  "terms": {
    "summary": "Pay for two mediation sessions.",
    "amount": 12500,
    "currency": "USD",
    "due_date": "2026-12-31",
    "sla_extension_days": 14
  },
  "passed_at": "2026-12-18T17:00:00Z"
}
```

Term mapping from real poll fields:

| Payload term | Source |
| --- | --- |
| `summary` | `poll.details` stripped of HTML and whitespace, falling back to `poll.title` |
| `amount` | `poll.custom_fields["amount"]` |
| `currency` | `poll.custom_fields["currency"]` |
| `due_date` | `poll.custom_fields["due_date"]`, falling back to `poll.closing_at.to_date.iso8601` |
| `sla_extension_days` | `poll.custom_fields["sla_extension_days"]` |
| `passed_at` | `poll.closed_at.utc.iso8601` |

Loomio has no native financial-term columns. `amount`, `currency`, `due_date`,
and `sla_extension_days` are exposed as poll custom fields
(`set_custom_fields`), permitted by `PermittedParams`, and serialized by
`PollSerializer`, so an API poll create/edit can supply them directly. Missing
values stay `null` rather than being invented. `discussion_id` is `null` for a
standalone poll not attached to a discussion.

## Running Loomio in development

Use a compatible toolchain (this checkout declares Ruby `4.0.10` in
`.ruby-version`). Following the repository's `DEVSETUP.md`:

```sh
mise install
bundle install
cp config/database.example.yml config/database.yml
createdb loomio_development
rake db:setup
bin/dev
```

Then open `http://localhost:8080`. After pulling this branch into an existing
development database, run `bin/rails db:migrate`. Dev scenario routes remain at
`/dev/`.

## Tests run here

The pure state-machine test and the pure webhook test run without Rails or
PostgreSQL:

```sh
ruby -Ilib test/recognition_gate_test.rb
ruby -Ilib test/recognition_webhook_test.rb
```

Results in this environment:

```text
$ ruby -Ilib test/recognition_gate_test.rb
11 runs, 30 assertions, 0 failures, 0 errors, 0 skips

$ ruby -Ilib test/recognition_webhook_test.rb
6 runs, 37 assertions, 0 failures, 0 errors, 0 skips
```

The webhook test stubs the HTTP transport class and asserts the exact JSON
keys, values, headers, URL, timeouts, error logging, and failure behavior.

RSpec specs were added for the model and controller changes:

- `spec/models/discussion_recognition_gate_spec.rb`
- `spec/controllers/api/v1/recognition_statements_controller_spec.rb`
- `spec/controllers/api/v1/polls_controller_recognition_gate_spec.rb`

They are not runnable in this checkout: there is no `rspec-rails` dependency,
no `.rspec`, and no `spec/rails_helper.rb`. They are written against Loomio's
existing fixtures and controller conventions for a future RSpec setup.

## Verification caveats

- Rails, PostgreSQL, the migration, and the RSpec specs were **not** booted or
  run here: the local runtime is Ruby 2.6.10 while the checkout requires Ruby
  4.0.10 and Rails `main`, and RSpec is not configured. All changed Ruby files
  were checked with `ruby -c`.
- The migration is plausible for this checkout's Rails 8.2 schema but has not
  been applied against a database.
- The webhook is best-effort and not retried; only failed-request logging and
  fail-safe return behavior are implemented.
- This is a backend prototype: the browser UI has the new `case_stage` field
  and label data available through serializers, but no custom recognition UI
  was added.
