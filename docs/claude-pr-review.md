# Claude PR review workflows

How `claude-pr-review.yml` and `claude-pr-review-cancel.yml` behave, for people and agents
changing them. Inputs, secrets, permissions and example callers are in the
[README](../README.md#claude-pr-review-claude-pr-reviewyml).

## `claude-pr-review.yml`

Runs `anthropics/claude-code-action@v1` in Haiku PR-review mode. Bakes in the
`review-team@jedwards1230-plugins` plugin and a read-only tool set; all inputs
are **additive** (they append to the defaults, not replace them).

Frontloads the PR diff, changed-file list, unresolved Claude review threads
and earlier Claude summaries so the agent reviews from context instead of
re-querying. New-file line numbers let the reviewer anchor each actionable
finding to an inline thread. The overview links to those threads; it does not
replace them.

A missing visual example on a UI PR is review context, not a code finding.
Check the current PR body as untrusted text only. If it has neither evidence
nor a limitation with reproduction steps, remind the author in the visible
summary, never an inline thread. This alone doesn't change the verdict.

### Large diffs

The prompt holds at most 50 KB of diff, after dropping lockfiles, images and
`dist`/`vendor`/`node_modules`. The `Compose review context` step fills it with
**whole files in priority order**: source (anything not matched below, so config
and workflows too), then tests, then docs, then deleted and generated files
(minified, snapshots, `*.pb.go`, CRD directories, `linguist-generated`).

Each file that doesn't fit is written to `$RUNNER_TEMP/review-diff/NNNN.diff`, in
the same line-numbered format, and listed in the prompt under "Files not shown
above". Source files are listed as "Must be opened", the rest as "Open when
relevant". When at least one source file is left out:

- **The review runs on `large_diff_model`** (default Sonnet) instead of a Haiku
  `model`. Haiku tended to review only what it was shown. A caller that set a
  non-Haiku `model` keeps it.
- **Every one of those files must be opened**, by the lead or a delegated agent.
  `Assess review completeness` checks the run's tool calls for a `Read` of, or a
  `Bash` command naming, the patch file or the repo path. A call that returned an
  error, a `Grep`, or a mention in a delegation prompt doesn't count. If one was
  never opened, the review is incomplete: a notice on the PR names the files and
  the check fails. This proves a file was opened, not that it was reviewed well.

Tests, docs and generated files left out never fail a review. If the check can't
read the run's output, it warns and passes.

### Summary format

The overview starts with a verdict and a short impact sentence (or review scope
for a clean review). If there are findings, **Open issues** is expanded by
default: severity, linked title and **New** or **Still open**, with blockers
first. Claude uses the URLs returned when GitHub posts new inline comments.
Prior Claude threads are included only when unresolved and still applicable on
the current code. A fix that hasn't had its thread resolved yet does not count.
If the thread lookup fails or the list exceeds 40, the overview notes the
coverage limit and the workflow leaves any existing request for changes in
place. Clean reviews omit the index.

**What changed in this PR** is collapsed, with a short summary of the changes.
**Review scope** is optional and only covers meaningful review limits. The H3
verdict still drives the existing request-changes backstop; the index does not
change the blocking bar or the optional draft behavior.

### Review depth and delegation

**Skill-first review depth, per part of the diff.** The agent first lists the
skills and agents available to it and splits the diff by language/domain.
Parts a domain skill covers (e.g. a language-quality plugin's review
checklist) it reviews inline with that skill loaded. Parts **no** domain skill
covers it delegates to the best-fitting agent (Task tool), even on a small diff
and even when another part is covered: with no matching skill the reviewer
works from general knowledge, and the failure mode is a confident wrong claim
about a half-known API, not silence. Covered parts are delegated too for large
diffs (~300+ changed lines), several dimensions needing real scrutiny, or
high-stakes surfaces (security/auth/data-integrity/destructive infra). Capped at
3 agents, preferring a skill-preloaded language-quality reviewer over a generic one.
Only the trivial class (docs, comments, plain config-value edits, dependency
bumps) skips both; permissions, secrets, auth and conditions never count as
trivial. Repos with a matching quality plugin should pass it via `extra_plugins`
(e.g. `go-quality@jedwards1230-plugins`) so both the skill and its reviewer
agent are available at review time.

**Delegation is foreground, and the review must finish before the turn ends.**
The prompt tells the lead to set `run_in_background: false` on every Task call
(all in one message so they run in parallel), wait for every agent to return
before writing the verdict, and never end its turn, or write a "will post once
the reviewer reports back" message, while one is outstanding. The run is
headless, so it ends when the lead ends its turn and an agent still working is
killed with it. Without the instruction the Agent tool starts a subagent in the
background (seen on a caller's review in October 2026): the lead said it would
post once the reviewer reported back, ended its turn, and the PR was left with
the placeholder. The prompt is backed by `CLAUDE_CODE_DISABLE_BACKGROUND_TASKS=1`
(documented in Claude Code's env-vars reference), which removes
`run_in_background` from the subagent tool and stops subagents being moved to
the background. It is set through the action's `settings` input (`env` key),
not step env, and is always on: `settings` is one JSON input, so the Run step
falls back to a literal JSON when the telemetry route emitted none, and the
route step's JSON carries the key too. The prompt is the
primary control and the env var is belt and braces; neither could be exercised
end to end outside Actions, so the safety net below is what catches a lead that
backgrounds anyway.

### Verdict, safety net and failures

**The agent writes the verdict; the action does not.** `claude-code-action`
never posts the agent's final chat message. `track_progress` creates a
placeholder comment up front ("I'll analyze this and get back to you."), and
the comment only gets the summary when the agent calls
`mcp__github_comment__update_claude_comment` with it as the whole body (the
prompt tells it to, after its inline comments and after every delegated agent
has returned). When the run ends the action prepends
`**Claude finished @user's task in Ns** —— [View job](run URL)`, a blank line
and `---` to whatever body is there, whether or not the agent ever wrote one, so
a placeholder reads as a finished review.

**The safety net looks for the verdict, not the header.** A final `Ensure review
verdict reached the PR` step treats the verdict as delivered only if this run
attempt's bot comment (one created since the review step started; the run URL
carries no attempt number, so a re-run must not inherit an earlier attempt's
verdict) has, after the one-line header and its `---` line, the `###` verdict
heading (🔴 / 🟡 / 🟢) the prompt mandates, outside code fences and `<details>`
blocks (the same view the backstop classifies on). A body that is still the
placeholder, or only an interim checklist, has none. Otherwise it posts the agent's result
text as a comment, recovering the case where the progress comment never got a
verdict. It does not key on the "Claude finished" header, which the action adds
even over a placeholder, and it does not compare against the placeholder text, so
a reworded placeholder is caught too. The backstop and `Assess review
completeness` key on the same heading. Any other layout or summary format reads
as "not delivered", so drift costs a cosmetic double-post, never a suppressed
verdict. It is idempotent and never fails the job.

**An unfinished review is reported, not recovered.** The `Assess review
completeness` step marks a run incomplete when a source file left out of the
prompt was never opened (see [Large diffs](#large-diffs)), when the result message's
`subagent_stats` shows delegated agents that never reported back
(`spawned > completed + failed`, missing fields count as 0; a `failed` agent
reported back, a `killed` one did not), or when an agent was started in the
background (`started_in_background > 0`) and the lead never wrote a `###`
verdict heading (the agent can finish just after the lead exits, so the counts
alone read as balanced). For an incomplete run the safety net does not post the
lead's result text, which is only "waiting on the reviewer" or a verdict on part
of the diff. It posts one
notice per run attempt, marked `<!-- claude-review-incomplete run=… attempt=…
-->`: "Review incomplete: N delegated agent(s) had not finished when the lead
agent exited — re-run the review." The request-changes backstop never dismisses
on a clear verdict from an incomplete review, since the blocker may be in what
the missing agent or the unopened file would have shown. `is_error` takes precedence over all of
this.

**Failure surfacing.** `claude-code-action` exits 0 even when the agent run
itself errored — a `401` (expired `CLAUDE_CODE_OAUTH_TOKEN` or bad/rotated
`ANTHROPIC_API_KEY`), `429` rate limit, or
`529` Anthropic overload all come back as `is_error: true` in the result JSON
while the step stays green, so a broken review looks identical to a clean pass. A
final `Fail if the review did not complete` step converts that into a real
**red check**: it reads the execution-output JSON and fails the job when
`is_error: true` (annotating the `api_error_status`/`subtype`). When there's *no*
execution output at all — the expected `claude-code-action` workflow-validation
skip (the PR's workflow file differs from the default branch, e.g. a PR that
edits the workflow or whose branch predates a workflow change on `main`) — it
does **not** fail, but emits a `::warning::` + summary note so the no-review is
visible (rebase the PR onto the default branch to get a review). The same step
also fails the job, with an `::error title=Claude review incomplete` annotation
and a step-summary block, when `Assess review completeness` flagged the run
incomplete (see above): `is_error` is false there, so without this a review the
lead abandoned mid-delegation, or one that skipped source files, would stay
green.

### CI context

With `ci_context` set, a `Wait for CI` job (`ci`) runs before `review`. It polls
the Actions API for each named workflow's `pull_request` run on the PR's head
commit. Without the input the job is skipped, which shows as one extra skipped
check, and the review behaves as before.

- **Why the reusable waits**, rather than the caller using `needs:`: `needs:`
  works only inside one workflow file, so the review would have to move into the
  CI workflow. That breaks what identifies a review run by its workflow file
  (history, health reports) and mixes CI failures with review failures. A
  `workflow_run` trigger would keep the files apart, but such a run has no
  `pull_request` payload and doesn't show up on the PR.
- **Why workflow runs, not check runs**: `actions: read` is enough for them, and
  callers already grant it.
- **Only a failed run stops the review.** Every other outcome, including the
  `ci` job breaking, lets the review run with the state named in the prompt, so
  a gap in CI can't silently turn reviews off. The `ci` job stays green when it
  stops a review: the failed workflow is already red.
- **Reports are untrusted.** A PR can change what its own CI uploads. `Collect CI
  reports` reads one named file from the artifact, strips control characters,
  quotes every line with `> ` so it can't imitate a prompt heading, and caps the
  total at 20 KB of whole lines. The full text is saved on the runner and named
  in the prompt when it was shortened. The heading and the untrusted-data notice
  are part of the step's output, so they are absent when the input is empty.
- **Runs are matched** by workflow file, head commit, head repository and, when
  GitHub lists them, PR number (two PRs can share a branch). The newest run wins.

### Self-hosted runners

The `runner` input replaces `runs-on` in both jobs, and its default keeps the GitHub-hosted
labels. It was written for ephemeral ARC pods that run unprivileged: no working `sudo`, no
Docker, outbound HTTPS only.

- **`Check the self-hosted runner` runs first, only when `runner` is set.** It fails on a
  missing tool, on `system_packages` without `sudo`, and on `mcp__github__*` tools without
  Docker (`claude-code-action` starts that MCP server with `docker run`). Later steps can't
  be relied on to report these, because several are best-effort. A new step that needs
  another tool, `sudo` or Docker needs a check here too.
- **No `sudo` skips the tailnet join instead of failing.** `tailscale/github-action` needs
  root, and the gateway and telemetry are best-effort everywhere else. So
  `Detect LiteLLM gateway / Lens telemetry config` warns and turns the join off. The review
  then uses `CLAUDE_CODE_OAUTH_TOKEN`, or `ANTHROPIC_API_KEY` without one. A caller that
  passes no `TS_*` secrets takes the same path without the warning. `sudo` appears only in
  the package install, the join, and the probe step that leaves the tailnet, and the last
  two run only after a join was attempted.
- **`claude-code-action` downloads what it needs as the runner user**: Bun, its npm
  packages, Claude Code and the plugin repos, from public HTTPS hosts. Its only `sudo` use
  is behind `allowed_non_write_users`, which this workflow doesn't set.
- **The `ci` job occupies a runner while it waits.** If the named CI workflow needs the same
  pool and no other runner is free, it can't start, and the wait gives up after at most
  12 minutes.

### Skipped PRs

**Skipped by default.** The `review` job's `if:` skips **draft** PRs (opt out
per repo with `review_drafts: true`) and **Dependabot** PRs (not configurable)
— dependency bumps and WIP iteration are low-signal for AI review. Dependabot
is guarded two ways: `github.actor == 'dependabot[bot]'` catches the PR
Dependabot opens, and a `startsWith(github.event.pull_request.head.ref,
'dependabot/')` head-branch check catches later `synchronize` events on the
same branch whose actor is *not* dependabot (a user rebase or a github-actions
push) — those slipped past the actor-only check and cost 2–3 paid review rounds
per dependabot PR. A job-level skip reports the check as `skipped`, which GitHub
counts as passing, so it never blocks merge. Other bot actors are governed by
`allowed_bots`, passed into claude-code-action. Any bot not in it hard-fails the
review with `Workflow initiated by non-human actor`. The default is
`github-actions,lilbro-paseo`:

- `github-actions` covers a CI auto-format or auto-fix push, which re-triggers
  `synchronize` as the github-actions bot.
- `lilbro-paseo` is the Paseo cloud agent's GitHub App (`lilbro-paseo[bot]`),
  which opens and pushes PRs on its own. That App already holds contents and
  workflows write on the repos it works in, so any branch it pushes already runs
  workflows with the repo's secrets. Reviewing its PRs exposes no new secret.

claude-code-action matches entries case-insensitively and strips a trailing
`[bot]` from both sides, so `lilbro-paseo` and `lilbro-paseo[bot]` are
equivalent. A caller that sets `allowed_bots` replaces the default, so it must
list both entries to keep them.

**Docs-only skip.** A `Detect docs-only diff` step also skips the actual
Claude call (`skip_docs_only: true` by default) when every changed file ends
in `.md` — a docs-only PR is low-signal for the multi-agent review-team
treatment and this avoids repeated full-cost re-reviews on doc-only PRs (e.g.
CONTRIBUTING/README rollouts). Set `skip_docs_only: false` to always review
docs changes too. Unlike the draft/Dependabot skip, this still runs the cheap
checkout + diff steps; the `Detect docs-only diff` step annotates the skip in
the job summary, and the later `Fail if the review did not complete` step
recognizes the same deliberate-skip condition and exits early — it does NOT
fall through to the generic "no execution output" warning path (that path is
reserved for the unexpected workflow-validation skip).

### Blocking reviews

**Blocking reviews.** Two independent inputs act on the same signal. The agent
decides, after posting its inline comments and before writing the summary,
whether the review found a BLOCKING issue (a correctness bug, a security or
data-integrity flaw, a broken build/interface, or clearly wrong behavior,
raised as an inline comment; never nits, style, or "consider" suggestions) and
leads its `###` verdict heading with 🔴 if and only if it did. A blocking issue
from an earlier round that is still unaddressed counts too: the agent does not
re-post the comment but still leads with 🔴.

- `request_changes_on_blocking` (**default on**): on a blocking verdict the agent
  submits a formal `REQUEST_CHANGES` review, authored by the Claude app
  (`claude[bot]`). It cannot do that with `gh pr review`, which stays on the deny
  floor: a plain allow would also let a prompt-injected PR run `--approve`, and
  prefix/glob rules are bypassable (body text containing `--request-changes`,
  quote-splitting). Instead the compose step generates
  `$RUNNER_TEMP/bin/claude-request-changes`, with the repo and PR number baked in
  from workflow contexts, and grants the agent only `Bash(<that absolute
  path>:*)`. The wrapper reads the review body from stdin, refuses an empty
  body, appends the marker `<!-- claude-review-request-changes -->`, rejects
  every argument (so no `--approve`, `--comment`, or other PR), and runs exactly
  `gh pr review <pr> --repo <repo> --request-changes --body-file -`. The prompt
  keeps the agent's review body to one sentence, two at most: changes are
  requested, with a pointer to the blocking inline comments and the review
  summary comment. The verdict and detail live only in that summary, so the
  formal review does not restate them. The deny floor is byte-identical in every
  flag combination.
- `draft_on_blocking` (default off, opt-in): the agent also runs
  `gh pr ready N --undo`, which is the only reason `Bash(gh pr ready:*)` is
  granted, and only when this input is on. With both on, the request for changes
  is submitted first and drafting is the final action.

**The backstop step.** `Request-changes backstop`, after `Ensure review verdict
reached the PR`, is the deterministic net under the agent and the only thing
that dismisses. It reads the verdict from the execution output: the last
main-thread `update_claude_comment` call whose body has a `###` verdict heading
(the run's final `result` text is only a prose recap, so it is a fallback). A
heading that starts with 🔴 is blocking and one that starts with 🟡 or 🟢 is
clear; a 🔴 in prose or a table, or a heading quoted inside a code fence or a
`<details>` block, never counts. Our reviews are identified by author
(`claude[bot]` from the agent's wrapper, or `github-actions[bot]` from this
step) + `CHANGES_REQUESTED` + the body marker. A blocking verdict with one of
ours outstanding changes nothing; with none outstanding (the agent forgot, or
the wrapper failed) the step submits one itself as `github-actions[bot]`. A
clear verdict dismisses every one of ours, unless the run is incomplete
(`Assess review completeness`), in which case it dismisses nothing. No verdict heading (an errored, cancelled,
docs-only-skipped, or unfinished run) changes nothing. The step is
best-effort: an API failure (a fork PR with a read-only token, a PR authored by
the same account, a dismissal restriction) is a `::warning::` and a job-summary
line, never a red check. It needs no permission beyond the
`pull-requests: write` the job already holds.

How the two interact: without drafting (the default) every push re-reviews, so
the run count is higher but a request for changes clears itself on the next
review that finds no blocking issue. With `draft_on_blocking` on, a blocking
review drafts the PR, and draft PRs are skipped, so the review that clears the
request only runs after the author marks the PR ready for review. A docs-only
skip, an errored or unfinished review, and a cancelled run all leave an
existing request in place until the next completed review (the step dismisses
only on a positive 🟡/🟢 verdict, never on silence). `draft_on_blocking`
defaulted to on before request-changes became the default; callers that set it
explicitly keep drafting until they change it (at the time of the flip: Agmente,
anyctl, dredge, earmark, gpu-arbiter, homelab-ansible, homelab-k8s and scrim).

Caveat: this repo's ruleset has `required_approving_review_count: 0`, so a
`CHANGES_REQUESTED` review is expected to be advisory rather than merge-blocking
wherever approvals are not required. Verify on rollout before relying on it as
a gate. Callers opt out with `request_changes_on_blocking: false`.

Inputs, secrets, caller permissions and a minimal caller:
[README](../README.md#claude-pr-review-claude-pr-reviewyml).

### Credentials, gateway and telemetry

**Credentials.** At least one of `CLAUDE_CODE_OAUTH_TOKEN` and `ANTHROPIC_API_KEY` is
required, checked at runtime rather than at startup. The OAuth token wins whenever the
subscription is used, and is never sent on the API-credit route. The API key is used only
off that route and only when there is no OAuth token.

**LiteLLM gateway + Lens telemetry (optional, best-effort).** On by default
whenever the caller passes the config; otherwise skipped silently (forks,
repos not opted in, callers outside the `jedwards1230` owner). The workflow joins a Tailscale tailnet via GitHub OIDC
workload identity (`tailscale/github-action`, `tags: tag:ci-llm`, no stored
Tailscale credential), probes each endpoint with a 10s timeout (the gateway probe
also presents the LiteLLM key), and:

- **Gateway** (`LITELLM_CI_BASE_URL` + `LITELLM_CI_KEY`): routes the review's
  model calls (`ANTHROPIC_BASE_URL`) through LiteLLM, taking the first route
  whose probe passes:
  1. **API credit** — LiteLLM `/anthropic-api` (derived from
     `LITELLM_CI_BASE_URL` by swapping the `/anthropic` suffix). LiteLLM
     authenticates the `x-litellm-api-key: Bearer …` header
     (`ANTHROPIC_CUSTOM_HEADERS`) and sends its own server-held Anthropic key
     upstream, so the review bills the homelab's Anthropic Console credit,
     capped by the key's LiteLLM budget. `claude_code_oauth_token` is left
     empty, so the subscription token is never sent to the gateway; the
     LiteLLM key stands in as the placeholder `anthropic_api_key` Claude Code
     needs to start, and LiteLLM replaces it upstream. The probe must answer
     2xx: a 404 (route not deployed), a key or budget rejection, or no answer
     moves on.
  2. **Pass-through on the subscription** — LiteLLM `/anthropic`. The
     caller's own Anthropic credential passes through untouched; the LiteLLM
     key goes only in the `x-litellm-api-key` header. Kept as the middle rung
     so a subscription-billed review is still logged in LiteLLM while the
     API-credit route is down or not yet deployed.
  3. **Direct Anthropic** on the subscription credential (OAuth preferred,
     `ANTHROPIC_API_KEY` fallback), as for a caller with no gateway.

  A key over its LiteLLM budget is rejected on both gateway routes, so it
  lands on rung 3. A budget that runs out *mid-review* is not caught by the
  start-of-run probe: that review fails (red `is_error` check) and the next
  one falls back.
- **Telemetry** (`LENS_CI_OTLP_ENDPOINT` + `LENS_TRACING_KEY`): Claude Code
  exports OTel **traces + logs with full content** (prompts, assistant
  responses, tool input/output) over OTLP `http/protobuf` to
  `<endpoint>/v1/traces` and `/v1/logs`, bearer-authenticated; metrics off.
  Resource attributes: `gen_ai.agent.name=claude-pr-review`, `vcs.owner.name`,
  `vcs.repository.name`, `vcs.change.id` (PR number),
  `cicd.pipeline.run.id`/`.attempt`.

The two halves gate independently. A failed tailnet join, an endpoint that
doesn't answer at the start of the run (no response or 5xx), or LiteLLM
rejecting the key falls back down the gateway ladder above / no telemetry
with a `::notice::`, and the review still runs. If nothing routes, the runner leaves
the tailnet before the review. A gateway that fails *mid-review* still fails
the run, and that surfaces as the usual red `is_error` check. The job summary
records which route each review took: `LiteLLM (API credit)`, `LiteLLM
pass-through (subscription)`, or `direct Anthropic (subscription)` / `(API key)`. claude-code-action forwards only an
allowlist of env names to Claude, so the allowlisted ones (base URL, headers,
the common `OTEL_*`) are set as step env and the rest (traces exporter, content
flags, enhanced-telemetry beta) go through the action's `settings` input; no
secret is in the settings JSON.

The tailnet join **must** stay in this reusable file. The Tailscale federated
identity trusts only OIDC tokens with `sub = repo:jedwards1230/*` (the caller
repo) **and** `job_workflow_ref = jedwards1230/release-workflows/.github/workflows/*`.
So a caller's own workflow (or a composite action) cannot join, and neither can
a third-party repo calling this reusable. Callers reach the gateway only through
a release-workflows reusable.

Two things to know before opting a repo in:

- **The model credential transits LiteLLM on the pass-through rung.** The
  caller's `CLAUDE_CODE_OAUTH_TOKEN` / `ANTHROPIC_API_KEY` is forwarded through
  `/anthropic` when the API-credit route is unavailable. LiteLLM's logging
  must not record forwarded auth headers. On the API-credit route only the
  LiteLLM key leaves the runner.
- **All six values are secrets, so they stay out of public logs.** The
  Tailscale client ID and audience and the two endpoint URLs are configuration,
  not credentials, but they are secrets rather than repo variables: `vars.*`
  print unmasked in run logs, and a public caller repo's logs are public. The
  runner masks each exact string, which also covers every URL built on top of
  one. Before the tailnet join, a `Mask gateway / telemetry hostnames` step
  masks two forms the exact-string masks miss, the bare hostname and the
  `<tailnet>.ts.net` domain, since a failed join or connection can print either
  in its stderr. The join runs with `log-mode: quiet`, so even a debug re-run
  doesn't echo `tailscale status --json`, which lists bare node labels that no
  mask covers. Masks are per job, so a new job that uses these secrets needs
  the same step.

All six must be passed explicitly (or via `secrets: inherit`) like the
Anthropic ones. Earlier releases read the four non-key values from caller repo
variables; this one reads only the secrets. A caller with the four still set as
variables (and not passed as secrets) reviews direct to Anthropic with no
telemetry, the same as an unconfigured caller. Mapping the four secrets against
a pin older than the release that declares them fails workflow validation
(`Invalid secret ... is not defined in the referenced workflow`), so re-pin in
the same change.

### Permission modes

**Permission modes.** With `permission_mode` empty, only allowlisted tools run and other
tool calls are silently denied. It is passed as an explicit
`--permission-mode acceptEdits`, so claude-code-action's auto-mode default (v1.0.273+)
never applies unasked, e.g. when a caller sets `allowed_bots: ''`. With `auto` (Claude
Code auto mode), non-allowlisted calls go to the safety classifier instead of being
denied, so the agent can run read-only verification. The classifier is an extra model
call (default Sonnet 5) that must be routable through LiteLLM. `bypassPermissions` is
rejected. A fixed deny list (Edit/Write, push/commit, `gh pr merge/close/review`,
`gh api`, curl/wget/nc, WebFetch) applies in every mode and wins over
`extra_allowed_tools`. The one narrow grant on top is the generated
`claude-request-changes` wrapper when `request_changes_on_blocking` is on (see
[Blocking reviews](#blocking-reviews)).

## `claude-pr-review-cancel.yml`

Cancels an in-flight `claude-pr-review.yml` run when its PR is **merged or
closed**. Needed because the review workflow only triggers on
opened/synchronize/ready_for_review/reopened, and its `concurrency:
cancel-in-progress` only supersedes a run on a re-push — a **merge** fires
`pull_request: closed`, which nothing listens to, so an in-flight review would
otherwise run to completion, burn tokens, and post comments onto an
already-merged PR. (GitHub does not auto-cancel runs on merge.)

A reusable workflow cannot self-trigger on `closed` (it only runs via
`workflow_call`), so the `closed` trigger lives in the **caller**; this reusable
holds the cancel logic. It finds in-progress/queued runs of the review workflow
for the PR's head branch and cancels them (excluding its own run).

A cancelled review (from this workflow, or superseded by a re-push through the
concurrency group) rewrites its own unfinished `track_progress` checklist
comment to a one-line "Review cancelled" note in a `cancelled()` step of
`claude-pr-review.yml`, so the PR is not left showing a review in progress.
claude-code-action exposes no comment id, so the step matches `claude[bot]`
comments created after its review step started that never reached the
"Claude finished" / "encountered an error" state. It uses the review's existing
`pull-requests: write` token (expected to suffice for editing another author's
PR comment, not yet confirmed by a live run; a refused PATCH only logs `WARN`).
This canceller stays `actions: write` only.

The input, caller permission and caller wiring:
[README](../README.md#claude-pr-review-cancel-claude-pr-review-cancelyml).

> The `if:` guards keep the review off `closed` events and the canceller off the
> review events. This repo's own `claude-pr-review-caller.yml` dogfoods it via a
> local-path call (`./.github/workflows/claude-pr-review-cancel.yml`).
