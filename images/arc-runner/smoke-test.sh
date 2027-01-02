#!/usr/bin/env bash
# Smoke-test a built arc-runner image under the restrictions its pods run with:
# uid 1001, no capabilities, no privilege escalation.
#
#   images/arc-runner/smoke-test.sh <image-ref> [arc-runner|arc-runner-browser]
#
# The second argument is the Dockerfile target the image was built from
# (default arc-runner). arc-runner-browser also starts Chromium and Electron.
#
# Expected versions come from the Dockerfile, so a bump needs no edit here.
set -euo pipefail

image="${1:?usage: smoke-test.sh <image-ref> [target]}"
target="${2:-arc-runner}"
case "$target" in
  arc-runner|arc-runner-browser) ;;
  *) echo "unknown target: $target" >&2; exit 1 ;;
esac
dockerfile="$(dirname "${BASH_SOURCE[0]}")/Dockerfile"

env_args=()
while IFS='=' read -r name version; do
  env_args+=(--env "$name=$version")
done < <(sed -n 's/^ARG \([A-Z_]*_VERSION=.*\)$/\1/p' "$dockerfile")

runner_version="$(sed -nE 's|^FROM ghcr\.io/actions/actions-runner:([0-9.]+)@sha256:.*|\1|p' "$dockerfile")"
env_args+=(--env "RUNNER_VERSION=${runner_version:?no runner version in the FROM line}")

# run <docker args...> <image>: runs the script on stdin in a container. Docker's
# default seccomp profile applies, like the RuntimeDefault profile of a pod.
run() {
  docker run --rm \
    --user 1001 --cap-drop ALL --security-opt no-new-privileges \
    "$@" bash -c "$(cat)"
}

run "${env_args[@]}" "$image" <<'IN_CONTAINER'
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

if [[ "$target" == arc-runner-browser ]]; then
  # Only what this test downloads; jobs bring their own versions.
  run --env PLAYWRIGHT_VERSION=1.66.1 --env ELECTRON_VERSION=45.8.3 "$image" <<'IN_CONTAINER'
set -euo pipefail

fail() { echo "FAIL: $*" >&2; exit 1; }

for tool in g++ xauth xdotool xvfb-run; do
  command -v "$tool" >/dev/null || fail "$tool missing"
done

work="$(mktemp -d)"
cd "$work"

cat > main.cpp <<'CPP'
#include <boost/version.hpp>
#include <iostream>
int main() { std::cout << "boost " << BOOST_LIB_VERSION << "\n"; }
CPP
g++ -Wall -Werror -o main main.cpp
echo "ok  g++ + $(./main)"

# shellcheck disable=SC2016 # expanded by the inner shell
xvfb-run -a bash -c '[[ "$(xdotool getdisplaygeometry)" =~ ^[0-9]+\ [0-9]+$ ]]' || fail "xdotool can't reach Xvfb"
echo "ok  xvfb + xdotool"

# Chromium's own sandbox needs user namespaces or a setuid helper. The default
# seccomp profile blocks the first and no_new_privs the second, so jobs must turn
# the sandbox off. Playwright does by default; Electron needs --no-sandbox.
if unshare --user true 2>/dev/null; then
  echo "--  user namespaces: available"
else
  echo "--  user namespaces: blocked, so Chromium and Electron run without their sandbox"
fi

playwright=(uvx --quiet --from "playwright==$PLAYWRIGHT_VERSION")
"${playwright[@]}" playwright install chromium >install.log 2>&1 || { cat install.log >&2; fail "playwright install"; }
cat > chromium.py <<'PY'
from playwright.sync_api import sync_playwright

with sync_playwright() as p:
    for headless in (True, False):
        browser = p.chromium.launch(headless=headless)
        page = browser.new_page()
        page.set_content("<h1>rendered</h1>")
        assert page.inner_text("h1") == "rendered"
        assert len(page.screenshot()) > 1000
        print(f"ok  chromium {browser.version} {'headless' if headless else 'headed in Xvfb'}")
        browser.close()
PY
xvfb-run -a "${playwright[@]}" python chromium.py || fail "Chromium did not start"

case "$(uname -m)" in x86_64) arch=x64 ;; aarch64) arch=arm64 ;; *) fail "unexpected arch $(uname -m)" ;; esac
curl -fsSL --retry 3 -o electron.zip \
  "https://github.com/electron/electron/releases/download/v$ELECTRON_VERSION/electron-v$ELECTRON_VERSION-linux-$arch.zip"
unzip -q electron.zip -d electron
mkdir app
echo '{"name":"smoke","version":"1.0.0","main":"main.js"}' > app/package.json
cat > app/main.js <<'JS'
const { app, BrowserWindow } = require("electron");
app.whenReady().then(async () => {
  const win = new BrowserWindow();
  await win.loadURL("data:text/html,<h1>rendered</h1>");
  const text = await win.webContents.executeJavaScript("document.body.innerText");
  console.log(`electron ${process.versions.electron} ${text}`);
  app.exit(0);
}).catch((err) => { console.error(err); app.exit(1); });
JS
timeout 60 xvfb-run -a electron/electron --no-sandbox app >electron.log 2>&1 || { cat electron.log >&2; fail "Electron did not start"; }
grep -qx "electron $ELECTRON_VERSION rendered" electron.log || { cat electron.log >&2; fail "Electron did not render"; }
echo "ok  electron $ELECTRON_VERSION in Xvfb"
IN_CONTAINER
fi

echo "smoke test passed: $image ($target, runner $runner_version)"
