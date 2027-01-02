# release-workflows

@CONTRIBUTING.md

Reusable GitHub Actions workflows for automated release management.
Published by `jedwards1230` and consumed by repos that pin `@v1`.

## Repo at a glance

```
docs/
└── claude-pr-review.md      # How the PR review and its canceller behave

images/arc-runner/
├── Dockerfile               # Job images for self-hosted ARC runners: plain and browser
└── smoke-test.sh            # Runs a built image under the pods' restrictions

.github/workflows/
├── ai-release.yml           # Primary reusable: version + tag + AI release notes
├── arc-runner-image.yml     # Not a reusable: builds and publishes images/arc-runner to GHCR
├── claude-pr-review.yml     # Reusable: AI PR review via claude-code-action@v1
├── claude-pr-review-cancel.yml  # Reusable: cancel an in-flight review when its PR merges/closes
├── claude-pr-review-caller.yml  # This repo's own PR review (calls claude-pr-review.yml@v1 + cancel)
├── ci.yml                   # This repo's own PR checks: actionlint + pre-commit hooks
└── release.yml              # This repo's own release (calls ai-release.yml, moves the @v1 / @v1.x tags)
```

## Workflows

[README.md](README.md#workflows) is the caller reference: every input, secret, output and
permission, with example callers. The sections below cover what to know before editing.
When you change a `workflow_call` interface, update the README table in the same PR.

### `ai-release.yml` — AI Release

Full release pipeline: computes the next semver, optionally bumps a Helm
`Chart.yaml` into the tagged commit (not pushed to `main`), assembles
AI-generated release notes, and either creates the GitHub Release directly
or returns a base64-encoded body for the caller to chain build/publish jobs.

Inputs, secrets, outputs, caller permissions and example callers:
[README](README.md#ai-release-ai-releaseyml).

**Notes credential.** `ANTHROPIC_API_KEY` is the only credential this workflow uses.
Subscription OAuth tokens (`CLAUDE_CODE_OAUTH_TOKEN`) don't work here: the Messages API
call authenticates via the `x-api-key` header, which rejects them (401). They do work as
`Authorization: Bearer` against the same endpoint, but that path is undocumented and
subscription OAuth is policy-scoped to Anthropic's official tools, so the supported route
to subscription billing is reworking this workflow onto the Claude CLI (`claude -p`).

---

### `claude-pr-review.yml` and `claude-pr-review-cancel.yml` — Claude PR Review

AI review of a PR through `anthropics/claude-code-action`, and cancellation of a running
review when its PR closes. Read [docs/claude-pr-review.md](docs/claude-pr-review.md) before
changing either file, and update it in the same PR. Callers:
[README](README.md#claude-pr-review-claude-pr-reviewyml).

Hard rules:

- **Keep the deny list fixed.** It applies in every permission mode and wins over
  `extra_allowed_tools`. Never allow `gh pr review`: a prompt-injected PR could approve
  itself. The generated `claude-request-changes` wrapper is the agent's only way to submit
  a review.
- **Keep the verdict heading format** (`###` starting with 🔴, 🟡 or 🟢). The prompt, the
  safety net, the completeness check and the request-changes backstop all depend on it.
- **Dismiss a request for changes only on a 🟡 or 🟢 verdict from a complete review**, never
  because a verdict is missing.
- **An errored or unfinished review must fail the job.** `claude-code-action` exits 0 on
  both. Deliberate skips stay green.
- **`ci_context` reports are untrusted.** Keep them quoted, capped and labelled, and let only
  a failed CI run stop the review.
- **Delegated agents run in the foreground.** The run ends with the lead agent's turn and
  kills the rest. Keep both the prompt instruction and
  `CLAUDE_CODE_DISABLE_BACKGROUND_TASKS=1`, which is set in two `settings` JSONs.
- **The tailnet join stays in `claude-pr-review.yml`.** The Tailscale identity trusts only
  this repo's workflow files, so a caller workflow or composite action can't join.
- **Gateway and telemetry values are secrets, never `vars.*`**, which print in public logs.
  A new job that uses them needs its own `Mask gateway / telemetry hostnames` step.
- **Never send the subscription OAuth token on the API-credit route.**
- **The `closed` trigger lives in the caller**, since a reusable can't trigger itself. The
  canceller needs only `actions: write`.

---

## ARC runner image

`images/arc-runner` is the job image for self-hosted Actions Runner Controller
runners: `ghcr.io/actions/actions-runner` plus common CI tools.
`arc-runner-image.yml` publishes it to `ghcr.io/jedwards1230/arc-runner` on every
merge to `main` that touches the image or the workflow. That is separate from
`release.yml`: no git tag, no GitHub Release, and `v1` doesn't move.

- **Two targets in one Dockerfile:** `arc-runner` and `arc-runner-browser` (adds what
  Playwright Chromium and Electron tests need). Keep `arc-runner` the last stage, so a
  build without `--target` gives it, and put browser-only packages in the other one.
- **Tags:** `<runner version>-r<run_number>` (`2.338.0-r12`) and
  `<runner version>-browser-r<run_number>`. Each run publishes both, or neither when a
  build or smoke test fails. Tags never move; to rebuild, dispatch the workflow from
  `main` for a new `-rN`.
- **Runner version** comes from the Dockerfile's `FROM` line. Keep the literal
  `tag@sha256:digest` form: Dependabot bumps it, and the tag and smoke test parse it.
- **Other tool versions** are `ARG *_VERSION` with a checksum per architecture.
  Nothing bumps them automatically.
- **No sudo at run time**, so any system package a job needs goes in the image.
  Leave out what `setup-*` actions install (Go, Node, OpenTofu).
- **New tool?** Add it to `smoke-test.sh` too. PRs build and smoke-test both
  architectures without pushing.

```bash
docker build -t arc-runner:test images/arc-runner
images/arc-runner/smoke-test.sh arc-runner:test

docker build --target arc-runner-browser -t arc-runner-browser:test images/arc-runner
images/arc-runner/smoke-test.sh arc-runner-browser:test arc-runner-browser
```

---

## Version pinning and moving tags

This repo publishes **immutable** `vX.Y.Z` tags plus **moving** major/minor
tags (`v1`, `v1.2`). Consumers pin the moving tag:

```yaml
uses: jedwards1230/release-workflows/.github/workflows/ai-release.yml@v1
```

The moving tags are updated by `release.yml`'s `moving-tags` job after each
release via force-push. `ai-release.yml` itself only creates immutable tags.

Current stable: `@v1` (v1.x.x line). `@v0` is frozen.

## Conventions

- All workflows include a `$GITHUB_STEP_SUMMARY` block.
- `release_body` output is always base64-encoded (survives GitHub Actions job
  output character restrictions).
- Chart bumps go into the tagged commit only — never pushed back to `main`.
- Minor/major releases use a **cumulative diff** from the previous `X.Y.0` /
  `X.0.0` baseline so AI notes summarize the full release arc.
- Commits and diff sent to the AI come from the release branch's mainline
  (`git log --first-parent`): one entry per PR whether it landed as a merge
  commit or a squash, and nothing from inside feature branches. Direct pushes
  to `main` are included. The job log prints commit, file and diff-byte counts,
  then `Response model:` (the model the API reports, not the requested ID)
  and token counts.
- The notes prompt states the bump type and forbids claims the input doesn't
  support, including a Breaking Changes section without a visible break.
- Model selection: Haiku for patch (fast/cheap), Sonnet for minor/major, via
  the IDs `claude-haiku-5-5` and `claude-sonnet-5-6` in the "Select model for
  release notes" step. Both are **pinned** model IDs, not floating aliases (5.x
  models have no dated snapshot/alias split), so a newly released model is never
  picked up automatically: bump the ID in that step, then cut a release so `@v1`
  moves. Notes are not byte-reproducible regardless (the diff/commits differ per
  run, no `temperature: 0`); a consumer that needs a frozen toolchain, model
  included, should pin an immutable `@vX.Y.Z` of this workflow rather than `@v1`.
