# Release Workflows

![Version](https://img.shields.io/github/v/release/jedwards1230/release-workflows?style=flat-square&color=blue)
![License](https://img.shields.io/github/license/jedwards1230/release-workflows?style=flat-square)

Reusable GitHub Actions workflows for automated release management with semantic versioning, AI-generated release notes, and GitHub Releases.

For Claude Code plugin marketplace validation, see [jedwards1230/claude-plugin-actions](https://github.com/jedwards1230/claude-plugin-actions).

## Features

- **AI Release Notes**: Anthropic-API-backed release notes with model selection by bump type (Haiku for patch, Sonnet for minor/major) and cumulative diff scoping (`ai-release.yml`)
- **Semantic Version Calculation**: Automatically calculates next version from existing tags
- **Helm Chart Bump**: Optionally bumps `version` + `appVersion` in a `Chart.yaml`, committed into the tagged commit (not pushed to main)
- **GitHub Releases**: Creates releases with proper tagging and artifact handling
- **Moving Tags**: Maintains major and minor version tags (e.g., `v1`, `v1.2`) for reusable-workflow consumers

## Workflows

### AI Release (`ai-release.yml`)

Full-featured release workflow: computes the next version (semver bump or explicit override), optionally bumps a Helm chart version into the tagged commit, generates AI release notes (Haiku for patch, Sonnet for minor/major, cumulative diff for non-patch), and either creates the GitHub Release directly or hands the body back to the caller to chain build/publish jobs.

The caller grants `contents: write` and `pull-requests: read`.

#### Inputs

| Input | Type | Required | Default | Description |
|-------|------|----------|---------|-------------|
| `service_name` | string | Yes | - | Short service identifier (e.g. `"my-app"`) used in commit messages |
| `service_description` | string | No | `""` | One-line description used in the AI prompt |
| `bump_type` | string | Yes | - | `patch`, `minor`, or `major` |
| `version_override` | string | No | `""` | Explicit `X.Y.Z` (ignores `bump_type`) |
| `tag_prefix` | string | No | `""` | Prefix before the `v` (e.g. `host-` → `host-v1.2.3`), for monorepos releasing several artifacts independently. Scopes both the previous-version lookup and the created tag. Empty gives plain `vX.Y.Z`. |
| `chart_path` | string | No | `""` | Path to a `Chart.yaml` to bump (committed into the tag, not pushed to main) |
| `release_branch` | string | No | `main` | Branch to release from |
| `dry_run` | boolean | No | `false` | Compute and preview without creating a tag or release |
| `create_release` | boolean | No | `false` | Create the GitHub Release directly |
| `latest` | boolean | No | `true` | Mark the release as "latest" (only when `create_release: true`) |

#### Secrets

| Secret | Required | Behavior |
|--------|----------|----------|
| `ANTHROPIC_API_KEY` | No | AI-generated notes (Haiku for patch, Sonnet for minor/major). When absent or the API call fails, the workflow falls back to GitHub's native release-notes API (`POST /repos/{owner}/{repo}/releases/generate-notes` — same content as `gh release create --generate-notes` produces). Final fallback (if both fail) is a minimal commit-list body. |

#### Outputs

| Output | Description |
|--------|-------------|
| `tag` | Release tag (e.g. `v1.2.3`, or `host-v1.2.3` with `tag_prefix`) |
| `version` | Version without leading `v` |
| `prev_tag` | Previous semver tag, or the root commit on a first release |
| `changelog_ref` | Diff baseline used for release notes (cumulative for minor/major) |
| `bump_type` | Resolved bump type |
| `release_body` | **Base64-encoded** release body markdown. Callers MUST decode before use — see the example below. Base64 is used because GitHub Actions strips newlines and limits character set on job outputs. |

#### Example: caller creates the release after build/publish

```yaml
jobs:
  prepare:
    uses: jedwards1230/release-workflows/.github/workflows/ai-release.yml@v1
    with:
      service_name: my-service
      service_description: "a thing that does X"
      bump_type: ${{ inputs.bump_type }}
      chart_path: charts/my-service/Chart.yaml
    secrets:
      ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}

  build:
    needs: prepare
    uses: ./.github/workflows/build.yml
    with:
      ref: ${{ needs.prepare.outputs.tag }}

  release:
    needs: [prepare, build]
    runs-on: ubuntu-latest
    permissions: { contents: write }
    steps:
      - run: echo "${{ needs.prepare.outputs.release_body }}" | base64 -d > body.md
      - uses: softprops/action-gh-release@v3
        with:
          tag_name: ${{ needs.prepare.outputs.tag }}
          name: Release ${{ needs.prepare.outputs.version }}
          body_path: body.md
```

#### Example: one-shot (no build steps in between)

```yaml
jobs:
  release:
    uses: jedwards1230/release-workflows/.github/workflows/ai-release.yml@v1
    with:
      service_name: my-tool
      bump_type: ${{ inputs.bump_type }}
      create_release: true
    secrets:
      ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}
```

### Claude PR Review (`claude-pr-review.yml`)

For a visible UI change, the reviewer checks the PR description for screenshots, a recording or a capture limitation with reproduction steps. If both evidence and fallback are missing, it reminds the author in the summary only. This does not block merging or verify the contents of attachments.

Reusable AI pull-request review built on `anthropics/claude-code-action`. Every input is optional. [docs/claude-pr-review.md](docs/claude-pr-review.md) explains how it behaves.

The caller grants `contents: read`, `actions: read`, `pull-requests: write` and `id-token: write`.

#### Inputs

| Input | Type | Default | Description |
|-------|------|---------|-------------|
| `focus` | string | `""` | Repo-specific guidance, appended to the prompt under `### Focus` |
| `extra_plugins` | string | `""` | Newline-separated `name@marketplace` entries, added to `review-team@jedwards1230-plugins`. Recommended: the repo's language-quality plugin(s), e.g. `go-quality@jedwards1230-plugins` |
| `extra_plugin_marketplaces` | string | `""` | Newline-separated marketplace git URLs, added to the default public marketplace |
| `extra_allowed_tools` | string | `""` | Comma-separated tools, added to the default read-only set. A fixed deny list wins over these in every permission mode; an entry it fully or partly overrides (e.g. `Edit(src/*)`, `Bash(gh:*)`) draws a warning annotation |
| `model` | string | `claude-haiku-5-5` | Review model |
| `large_diff_model` | string | `claude-sonnet-5-6` | Model used instead of `model` when a changed source file didn't fit in the prompt. Applies only when `model` is a Haiku model. `""` turns it off. See [Large diffs](docs/claude-pr-review.md#large-diffs) |
| `max_turns` | number | `50` | Max agent turns |
| `permission_mode` | string | `""` | Empty runs only allowlisted tools. `auto` sends other tool calls to Claude Code's safety classifier instead of denying them. No other value is accepted |
| `allowed_bots` | string | `github-actions,lilbro-paseo` | Comma-separated bot actors allowed to trigger a review, or `*` for all. Matched case-insensitively, with or without `[bot]`. Setting it replaces the default, so keep both entries when adding a bot. `lilbro-paseo` is the Paseo cloud agent's GitHub App; see [Skipped PRs](docs/claude-pr-review.md#skipped-prs) |
| `request_changes_on_blocking` | boolean | `true` | A blocking review submits a formal `REQUEST_CHANGES` review; a later review that finds no blocking issue dismisses it. See [Blocking issues](#blocking-issues) |
| `draft_on_blocking` | boolean | `false` | A blocking review also converts the PR to a draft (`gh pr ready --undo`), pausing automatic re-reviews until the author marks it ready for review |
| `review_drafts` | boolean | `false` | Review draft PRs too |
| `skip_docs_only` | boolean | `true` | Skip the review when every changed file is Markdown |
| `ci_context` | string | `""` | Workflow file names (e.g. `render-check.yml`) to wait for before reviewing. If one fails, the review is skipped; otherwise its report goes into the prompt. See [CI results in the review](#ci-results-in-the-review) |
| `system_packages` | string | `""` | Whitespace- or newline-separated apt packages to install before the agent starts, for repos whose build or tests need system libraries (e.g. `libdbus-1-dev`). Names only: each must match `^[a-z0-9][a-z0-9._+-]*$`, or the job fails. Needs `sudo` on the runner |
| `runner` | string | `""` | Runner label for every job, e.g. a self-hosted ARC scale set. Empty uses GitHub-hosted runners. See [Self-hosted runners](#self-hosted-runners) |

#### Secrets

| Secret | Required | Description |
|--------|----------|-------------|
| `CLAUDE_CODE_OAUTH_TOKEN` | One of the two | Claude subscription token (`claude setup-token`, Pro/Max/Team plan). Preferred over `ANTHROPIC_API_KEY`; the fallback when the LiteLLM API-credit route is configured but unavailable. Lasts about a year with no auto-refresh, so a review failing with 401 usually means it expired |
| `ANTHROPIC_API_KEY` | One of the two | Metered API key, used only without an OAuth token and off the API-credit route |
| `LITELLM_CI_KEY` | No | LiteLLM virtual key. Enables the gateway routes; its budget caps the API-credit route |
| `LITELLM_CI_BASE_URL` | No | LiteLLM `/anthropic` pass-through URL on the tailnet, e.g. `https://<host>.<tailnet>.ts.net/anthropic`. Must end in `/anthropic`: the API-credit route (`/anthropic-api`, same host) is derived from it |
| `LENS_TRACING_KEY` | No | LiteLLM Lens upload-only tracing key. Enables telemetry |
| `LENS_CI_OTLP_ENDPOINT` | No | Lens OTLP ingest base URL without a `/v1/...` suffix, e.g. `https://<host>.<tailnet>.ts.net/lens-ingest` |
| `TS_OAUTH_CLIENT_ID` | No | Tailscale federated-identity client ID, needed for the gateway and for telemetry |
| `TS_AUDIENCE` | No | Tailscale federated-identity audience, needed for the gateway and for telemetry |

#### Minimal caller

```yaml
on:
  pull_request:
    types: [opened, synchronize, ready_for_review, reopened]

permissions:
  contents: read
  actions: read
  pull-requests: write
  id-token: write

jobs:
  review:
    uses: jedwards1230/release-workflows/.github/workflows/claude-pr-review.yml@v1
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }} # subscription (fallback when the API-credit route is down)
      ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }} # metered API (only without an OAuth token)
      # optional: LiteLLM gateway (API-credit route) + Lens telemetry
      LITELLM_CI_KEY: ${{ secrets.LITELLM_CI_KEY }}
      LENS_TRACING_KEY: ${{ secrets.LENS_TRACING_KEY }}
      TS_OAUTH_CLIENT_ID: ${{ secrets.TS_OAUTH_CLIENT_ID }}
      TS_AUDIENCE: ${{ secrets.TS_AUDIENCE }}
      LITELLM_CI_BASE_URL: ${{ secrets.LITELLM_CI_BASE_URL }}
      LENS_CI_OTLP_ENDPOINT: ${{ secrets.LENS_CI_OTLP_ENDPOINT }}
```

#### Self-hosted runners

Set `runner` on both workflows to run the whole review on your own runners:

```yaml
jobs:
  review:
    if: github.event.action != 'closed'
    uses: jedwards1230/release-workflows/.github/workflows/claude-pr-review.yml@v1
    with:
      runner: my-arc-runners
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}

  cancel-review:
    if: github.event.action == 'closed'
    permissions:
      actions: write
    uses: jedwards1230/release-workflows/.github/workflows/claude-pr-review-cancel.yml@v1
    with:
      runner: my-arc-runners
```

The runner needs `awk`, `curl`, `gh`, `git`, `jq`, `unzip` and outbound HTTPS. The [ARC runner image](#arc-runner-image) has all of them. It doesn't need `sudo` or Docker, with these limits:

| Without | Effect |
|---|---|
| `sudo` | `system_packages` fails the review at the start: put the packages in the runner's image. With the `TS_*` secrets passed, the tailnet join is skipped with a warning, and the review goes direct to Anthropic without telemetry |
| Docker | An `mcp__github__*` entry in `extra_allowed_tools` fails the review at the start |

With `ci_context`, the waiting job holds one runner while the named workflows run, so allow at least two at once. Use self-hosted runners only for private repos: a fork's PR can run code on them. [Self-hosted runners](docs/claude-pr-review.md#self-hosted-runners) has the details.

#### CI results in the review

Name a workflow in `ci_context` to hold the review until that workflow passes, and to show the reviewer what it found:

```yaml
    with:
      ci_context: render-check.yml
```

The named workflow runs on `pull_request`. To give the reviewer a report, it uploads an artifact named `review-context` that holds one file, `review-context.md`:

```yaml
      - uses: actions/upload-artifact@<sha>
        with:
          name: review-context
          path: ${{ runner.temp }}/review-context.md
          overwrite: true # "Re-run all jobs" uploads it again
```

| The workflow's run on the PR's head commit | Review |
|---|---|
| Passed | Runs with the report, or with a note that there is none |
| Failed, timed out or couldn't start | Skipped |
| Never started or was cancelled (90 seconds per workflow), or is still running after 12 minutes in total for all workflows | Runs, with a note |

Put the most important lines first: all reports together get 20 KB of the prompt, and the reviewer is pointed to a file for the rest. Leave secrets out, because anyone who can read the repo can download the artifact. After re-running a failed workflow without a new push, use **Re-run all jobs** on the review workflow too. [CI context](docs/claude-pr-review.md#ci-context) explains the design.

#### Blocking issues

A **blocking** issue is a correctness bug, a security or data-integrity flaw, a broken build/interface, or clearly wrong behavior; never nits or style. The formal `REQUEST_CHANGES` review is authored by `claude[bot]`. The agent submits it through a generated wrapper that takes no arguments and can only request changes on this PR; the review body is a one- or two-sentence pointer to the blocking inline comments and the summary comment, which holds the verdict and detail. It is never given raw `gh pr review`, which would also allow `--approve`. A workflow step backstops it: it submits the review if the agent did not, and does the dismissing. Opt out with `request_changes_on_blocking: false`.

Without drafting, every push re-reviews (more runs) and a request for changes clears itself on the next review that finds no blocking issue. With `draft_on_blocking: true`, the clearing review only runs once the author marks the PR ready for review. A docs-only skip or an errored review leaves an existing request in place until the next completed review. Callers that set `draft_on_blocking: true` explicitly keep drafting. Where the base branch requires no approving reviews (`required_approving_review_count: 0`, as on this repo's own ruleset), a `CHANGES_REQUESTED` review is expected to be advisory rather than merge-blocking; verify on rollout.

**Billing.** With the optional LiteLLM gateway secrets passed, a review bills the homelab's Anthropic API credit through LiteLLM's `/anthropic-api` route (LiteLLM's server-held key, capped by the `LITELLM_CI_KEY` budget). If that route is down, not deployed, or the key is over budget, the review falls back to the caller's subscription credential (`CLAUDE_CODE_OAUTH_TOKEN`), through the LiteLLM `/anthropic` pass-through or direct to Anthropic. The job summary's **Model route** line says which. Details in [docs/claude-pr-review.md](docs/claude-pr-review.md#credentials-gateway-and-telemetry).

### Claude PR Review Cancel (`claude-pr-review-cancel.yml`)

Cancels an in-flight review when its PR is merged or closed, which GitHub doesn't do on its own.

| Input | Type | Default | Description |
|-------|------|---------|-------------|
| `review_workflow` | string | `PR Review` | Display name (`name:`) of the caller workflow whose runs to cancel. Set it if yours is named differently, or nothing is cancelled |
| `runner` | string | `""` | Runner label for the job. Empty uses `ubuntu-latest`. It needs `gh` and `jq` |

It takes no secrets. The calling job grants `actions: write`. Keep the review caller's `permissions` block, add `closed` to its triggers, and add a guarded job:

```yaml
name: PR Review

on:
  pull_request:
    types: [opened, synchronize, ready_for_review, reopened, closed]

jobs:
  review:
    if: github.event.action != 'closed'
    uses: jedwards1230/release-workflows/.github/workflows/claude-pr-review.yml@v1
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
      ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}

  cancel-review:
    if: github.event.action == 'closed'
    permissions:
      actions: write
    uses: jedwards1230/release-workflows/.github/workflows/claude-pr-review-cancel.yml@v1
```

## ARC Runner Image

[`images/arc-runner`](images/arc-runner/Dockerfile) is a job image for self-hosted [Actions Runner Controller](https://github.com/actions/actions-runner-controller) runners. It adds common CI tools to the official [`actions-runner`](https://github.com/actions/runner/pkgs/container/actions-runner) image, for pods that run as uid 1001 with no capabilities and no `sudo`:

- **CLIs:** `gh`, `helm`, `kubeconform`, `pre-commit`, `shellcheck`, `uv`, `yq`
- **System packages:** `gcc`, `make` and libc headers (enough for `go test -race`), `pip`, `pipx`, `venv`, `xz`, `zip`
- **Already in the base:** `curl`, `git`, `jq`, `python3`, `unzip`

Go, Node and OpenTofu are left to the `setup-*` actions.

```
ghcr.io/jedwards1230/arc-runner:<runner version>-r<build number>   # e.g. 2.338.0-r12
```

Images are built for `linux/amd64` and `linux/arm64`. Tags never move, and there is no `latest`. [`arc-runner-image.yml`](.github/workflows/arc-runner-image.yml) publishes a new one on each merge to `main` that changes the image, independently of this repo's own releases.

## Version Pinning

You can pin to specific versions of these workflows:

- **Latest stable**: `@v1` (recommended for production)
- **Specific version**: `@v1.14.2`, or its commit SHA with a `# v1.14.2` comment (for maximum stability)
- **Latest changes**: `@main` (for development/testing)

## Tagging Strategy

The workflows create three types of tags:

1. **Specific version tags**: `v1.2.3` - Exact version
2. **Minor version tags**: `v1.2` - Latest patch in the minor version
3. **Major version tags**: `v1` - Latest release in the major version

This allows for flexible version pinning in consuming repositories.

## Requirements

- Repository must have semantic version tags (e.g., `v1.0.0`, `v1.2.3`)
- Workflows require `contents: write` permissions for creating releases and tags
- For version badges, use the dynamic [shields.io endpoint](https://shields.io/badges/git-hub-release) (e.g., `https://img.shields.io/github/v/release/owner/repo`) — it auto-tracks the latest release without needing CI to rewrite the badge file

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for build/test/lint commands, branch and commit conventions, PR process, and release instructions.

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.
