#!/usr/bin/env bash
# Smoke-test a built arc-runner image under the restrictions its pods run with:
# uid 1001, no capabilities, no privilege escalation.
#
#   images/arc-runner/smoke-test.sh <image-ref>
#
# Expected versions come from the Dockerfile, so a bump needs no edit here.
set -euo pipefail

image="${1:?usage: smoke-test.sh <image-ref>}"
dockerfile="$(dirname "${BASH_SOURCE[0]}")/Dockerfile"

env_args=()
while IFS='=' read -r name version; do
  env_args+=(--env "$name=$version")
done < <(sed -n 's/^ARG \([A-Z_]*_VERSION=.*\)$/\1/p' "$dockerfile")

runner_version="$(sed -nE 's|^FROM ghcr\.io/actions/actions-runner:([0-9.]+)@sha256:.*|\1|p' "$dockerfile")"
env_args+=(--env "RUNNER_VERSION=${runner_version:?no runner version in the FROM line}")

docker run --rm --interactive \
  --user 1001 --cap-drop ALL --security-opt no-new-privileges \
  "${env_args[@]}" "$image" bash -s <<'IN_CONTAINER'
set -euo pipefail

fail() { echo "FAIL: $*" >&2; exit 1; }

# check <expected version, or "" for any> <command...>
check() {
  local want="$1" out
  shift
  out="$("$@" 2>&1)" || fail "$* exited non-zero: $out"
  [[ "$out" == *"$want"* ]] || fail "$*: expected $want, got: $(tail -n 2 <<<"$out")"
  printf 'ok  %-46s %s\n' "$*" "$(grep -m1 -F -- "${want:-.}" <<<"$out" | cut -c1-70)"
}

[[ "$(id -u)" == 1001 ]] || fail "running as uid $(id -u), expected 1001"
[[ "$(awk '/^CapEff/ {print $2}' /proc/self/status)" == 0000000000000000 ]] || fail "capabilities not dropped"

[[ -x /home/runner/run.sh ]] || fail "/home/runner/run.sh missing or not executable"
check "$RUNNER_VERSION" /home/runner/bin/Runner.Listener --version

check "$GH_VERSION" gh --version
check "$HELM_VERSION" helm version --short
check "$KUBECONFORM_VERSION" kubeconform -v
check "$PRE_COMMIT_VERSION" pre-commit --version
check "$SHELLCHECK_VERSION" shellcheck --version
check "$UV_VERSION" uv --version
check "$UV_VERSION" uvx --version
check "$YQ_VERSION" yq --version
for tool in curl gcc git jq make pipx python3 xz zip; do
  check "" "$tool" --version
done
check "" python3 -m pip --version
check "" unzip -v

work="$(mktemp -d)"
cd "$work"

# Threads and libc headers, as the cgo race detector needs.
cat > main.c <<'C'
#include <pthread.h>
#include <stdio.h>
static void *run(void *arg) { return arg; }
int main(void) {
  pthread_t t;
  if (pthread_create(&t, NULL, run, NULL) || pthread_join(t, NULL)) return 1;
  puts("compiled and ran");
  return 0;
}
C
printf 'main: main.c\n\tgcc -Wall -Werror -pthread -o $@ $<\n' > Makefile
make -s main
[[ "$(./main)" == "compiled and ran" ]] || fail "compiled C program did not run"
echo "ok  make + gcc"

python3 -m venv venv
venv/bin/python -m pip --version >/dev/null || fail "venv has no pip"
echo "ok  python3 -m venv"

# User-level installs must be writable and on PATH.
mkdir -p "$HOME/.local/bin" "$HOME/.cache"
[[ -w "$HOME/.local/bin" && -w "$HOME/.cache" ]] || fail "$HOME/.local/bin or $HOME/.cache not writable"
[[ ":$PATH:" == *":$HOME/.local/bin:"* ]] || fail "$HOME/.local/bin not on PATH"
echo "ok  user install dir"
IN_CONTAINER

echo "smoke test passed: $image (runner $runner_version)"
