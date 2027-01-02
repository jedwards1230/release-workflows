# Contributing to release-workflows

Reusable GitHub Actions workflows for automated release management with semantic versioning, AI-generated release notes, and GitHub Releases. All changes go through the workflow below.

## Prerequisites

- [pre-commit](https://pre-commit.com/) for local git hooks
- [actionlint](https://github.com/rhysd/actionlint) for workflow linting (CI runs it on every PR)

## Build, test & lint

This repo contains GitHub Actions workflow files and one container image in two variants (`images/arc-runner`). Run these locally before opening a PR:

```bash
# Validate YAML syntax, whitespace, and line endings
pre-commit run --all-files

# Only if you changed images/arc-runner: build and smoke-test it (needs Docker)
docker build -t arc-runner:test images/arc-runner
images/arc-runner/smoke-test.sh arc-runner:test
# The browser variant: add --target arc-runner-browser to the build, and
# arc-runner-browser as the smoke test's second argument

# Lint workflow files for Actions-specific correctness
actionlint
```

## Testing a review change before releasing it

CI only lints. This repo's own PR review calls the released `@v1`, so a PR here is never reviewed by the code it changes. To exercise a change to `claude-pr-review.yml`, run it in one caller repo before `v1` moves:

1. Push the change to a branch here and copy its full commit SHA.
2. In one low-traffic caller repo, open a PR that changes only the `uses:` pin to `claude-pr-review.yml@<sha>`, and **merge it**. `claude-code-action` skips the review when the caller file differs from the default branch, so this PR passes without a real review and proves nothing.
3. Open a new PR in that repo, branched from the updated default branch, that doesn't touch the caller file. Change at least one non-Markdown file (docs-only diffs are skipped) and don't leave it as a draft (drafts are skipped).
4. Check that run: `gh api repos/<owner>/<caller>/actions/runs/<run-id> --jq '.referenced_workflows'` shows your SHA, the review step ran rather than being skipped, and the PR has a summary comment with a 🔴, 🟡 or 🟢 verdict. When it reports findings, expand/collapse **Open issues**, open a link to check that it goes to the inline thread, and verify the linked count. On a clean review the index should be absent. A green check alone is not proof.
5. Release, then restore the caller's previous ref or move it to the new release.

## Testing an ai-release change before releasing it

With `dry_run: true`, `ai-release.yml` computes the version and writes the notes, but skips the chart bump, the tag and the GitHub Release. To exercise a change, dry-run it from one caller repo before `v1` moves:

1. Push the change to a branch here and copy its full commit SHA.
2. Pick a low-traffic caller whose `release.yml` has a `dry_run` dispatch input and passes it to `ai-release.yml`. Read the caller's other jobs first: the `tag` output is set in a dry run too, so any job that builds, publishes or moves tags must check `dry_run` itself.
3. In that repo, push a temporary branch that changes only the `uses:` pin to `ai-release.yml@<sha>`. Don't open a PR.
4. Start the dry run from that branch:

   ```bash
   gh workflow run release.yml --repo <owner>/<caller> --ref <branch> -f bump_type=minor -f dry_run=true
   ```

   The notes still describe the caller's `main` (`release_branch`), not your temporary branch. `minor` and `major` use Sonnet and the changes since the last `X.Y.0` or `X.0.0`; `patch` uses Haiku and the changes since the last tag. The run makes one small paid model call.
5. Check that run. A green check alone is not proof, because the workflow falls back to GitHub's native notes when the model call fails.
   - `gh api repos/<owner>/<caller>/actions/runs/<run-id> --jq '.referenced_workflows'` shows your SHA.
   - The `Commit version bump and create tag` and `Create GitHub Release` steps were skipped.
   - The job log has `Response model:` and `Release body assembled from: ai`, and the run summary shows the notes.
6. Delete the temporary branch, and check that the caller's tags and releases haven't changed.

A branch can read the caller's repository secrets, but not the secrets of an environment that only allows `main`. If the log says `ANTHROPIC_API_KEY not set`, the caller doesn't pass the key and the run tests only the fallback.

A dry run doesn't exercise the chart bump, the tag push or creating the release.

## Documentation

Keep documentation current as part of the change, not as a follow-up — update the README and any affected sections in the same PR. A new or changed workflow input/output → the relevant table in `README.md`; a changed release mechanic → the Releases section below.

## Before you open a PR

- Make sure all CI checks pass locally first — run the formatter, linter, and tests.
- Run `pre-commit run --all-files` (this repo uses pre-commit hooks).

## Branching & commits

- Branch off `main`; never commit directly to `main`.
- Use [Conventional Commits](https://www.conventionalcommits.org/) prefixes (`feat:`, `fix:`, `docs:`, `chore:`, `refactor:`, `test:`, …).
- Sign your commits where possible (`git commit -S`).
- Keep each PR focused; delete dead code rather than commenting it out.

## Pull requests

- Open the PR against `main`.
- Every PR runs CI ([`ci.yml`](.github/workflows/ci.yml): actionlint and the pre-commit hooks). Resolve **all** review threads before the PR is merged.
- An automated code review runs on each PR via this repo's own `claude-pr-review.yml@v1` reusable (dogfooded in `claude-pr-review-caller.yml`); address and resolve its threads like any other review.
- A PR can be merged once CI is green and all review threads are resolved.

## Releases

Releases are triggered by manual `workflow_dispatch` on [`.github/workflows/release.yml`](.github/workflows/release.yml). Choose a `version_type` (`patch`, `minor`, or `major`) or supply a `custom_version`. The workflow calls `ai-release.yml` to cut an immutable `vX.Y.Z` tag with AI-generated release notes, then the `moving-tags` job force-moves the major and major.minor tags — `v<MAJOR>` and `v<MAJOR>.<MINOR>`, today `v1` and `v1.8` — so consumers pinning `@v1` automatically receive the new release. Moving major/minor tags are intentional here — as a reusable-workflows repo, consumers pin `@v1`, not `@v1.2.3`. No `semver:*` label is needed.

The ARC runner image is not part of these releases: [`arc-runner-image.yml`](.github/workflows/arc-runner-image.yml) publishes it when a change to it merges to `main`.
