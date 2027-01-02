# Shared job image for self-hosted Actions Runner Controller (ARC) runners:
# the official runner image plus the CLI tools our jobs expect to find.
#
# sudo doesn't work at run time (the pods drop all capabilities and disallow
# privilege escalation), so a job can't apt-get what is missing: system packages
# must be baked in here. Go, Node and OpenTofu are left out on purpose; setup-*
# actions install the version each project wants.
#
# Two targets, published under separate tags:
#   arc-runner           the default (last) stage
#   arc-runner-browser   adds what Playwright Chromium and Electron tests need

# Keep the literal `tag@digest` form: Dependabot updates both parts together, and
# the published tag and the smoke test read the runner version from this line.
FROM ghcr.io/actions/actions-runner:2.339.1@sha256:c42d2486c3e48af611257202bf1616cceaa916d5b56d5a1c84a5a138d206e84f AS base

# The base sets these to actions/runner; `source` is also what links the GHCR
# package to this repo.
LABEL org.opencontainers.image.source="https://github.com/jedwards1230/release-workflows" \
      org.opencontainers.image.title="arc-runner" \
      org.opencontainers.image.description="GitHub Actions runner image for self-hosted ARC runners, with common CI tools"

SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

USER root

# Already in the base: bash, curl, git, jq, openssh-client, python3, unzip.
# gcc + libc6-dev are what cgo needs (`go test -race`). Ubuntu drops superseded
# package versions from its archive, so exact apt pins would break rebuilds.
# hadolint ignore=DL3008
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        gcc \
        libc6-dev \
        make \
        pipx \
        python3-pip \
        python3-venv \
        xz-utils \
        zip \
    && rm -rf /var/lib/apt/lists/*

# Dependabot doesn't track these. To bump one, change its version here and both
# of its checksums below (from the release's published checksums).
ARG GH_VERSION=2.108.0
ARG HELM_VERSION=4.3.3
ARG KUBECONFORM_VERSION=0.8.0
ARG PRE_COMMIT_VERSION=4.7.0
ARG SHELLCHECK_VERSION=0.12.0
ARG UV_VERSION=0.14.0
ARG YQ_VERSION=4.55.1

# pre-commit is its official zipapp: one checksummed file, dependencies included.
# hadolint ignore=DL3003,SC2164
RUN arch="$(dpkg --print-architecture)"; \
    case "$arch" in \
      amd64) \
        uname_arch=x86_64; \
        gh_sha=09e70fd99387e52be0194131aafbac111d3404970ccc0a936f77654bba5f691e; \
        helm_sha=6cdf79e68da335e67f615c89c9ff090ff4733dbfef5ee8fd5f93ffbdd7460656; \
        kubeconform_sha=9bc2bffbf71f261128533edaf912153948b7ff238f9a531ae6d34466ec287883; \
        shellcheck_sha=28827970d4166f58329182a0593f506ea54b40e34f18414ff43392baff9dc754; \
        uv_sha=5ef099434875a9c9178db4c6d058b829f9b0619aaf9258ee38dec848acc216b9; \
        yq_sha=6e92be74575f4a03255b0aff9f7fcba37071a26c955387d4f62ca21ed4e190e9 ;; \
      arm64) \
        uname_arch=aarch64; \
        gh_sha=46bb1b078dc84ce817b6a14dc1eeb3e1d7c7e6c16f61a84b73ed8a2f4466df02; \
        helm_sha=4df87b2eb63600185b960efb3eb16524e4cc50a0165555943639fae4ca462637; \
        kubeconform_sha=1f53fc8e81258197a35e8603054162a5af1de8c5af13746c71ab680d9534ed87; \
        shellcheck_sha=ce1d8583a588c1065afc6808ee2d80746d463228323281e625300b3c5df35491; \
        uv_sha=8c02faed8eca1fba99194a9ee56c4795ff78d894bb28559cc2898257d7a88fef; \
        yq_sha=69d0349df0e6b6bcedc7261d4672c09169505fbbbce277e4a20dcec8ee7580e9 ;; \
      *) echo "unsupported architecture: $arch" >&2; exit 1 ;; \
    esac; \
    pre_commit_sha=393488513aed286d7a5a978a1fe79b2f5a8802927242a2d241ff10c1a8e8c885; \
    tmp="$(mktemp -d)"; \
    cd "$tmp"; \
    fetch() { \
      curl -fsSL --retry 3 -o "$1" "$3"; \
      echo "$2  $1" | sha256sum -c -; \
    }; \
    github=https://github.com; \
    fetch gh.tgz "$gh_sha" "$github/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_${arch}.tar.gz"; \
    fetch helm.tgz "$helm_sha" "https://get.helm.sh/helm-v${HELM_VERSION}-linux-${arch}.tar.gz"; \
    fetch kubeconform.tgz "$kubeconform_sha" "$github/yannh/kubeconform/releases/download/v${KUBECONFORM_VERSION}/kubeconform-linux-${arch}.tar.gz"; \
    fetch pre-commit "$pre_commit_sha" "$github/pre-commit/pre-commit/releases/download/v${PRE_COMMIT_VERSION}/pre-commit-${PRE_COMMIT_VERSION}.pyz"; \
    fetch shellcheck.txz "$shellcheck_sha" "$github/koalaman/shellcheck/releases/download/v${SHELLCHECK_VERSION}/shellcheck-v${SHELLCHECK_VERSION}.linux.${uname_arch}.tar.xz"; \
    fetch uv.tgz "$uv_sha" "$github/astral-sh/uv/releases/download/${UV_VERSION}/uv-${uname_arch}-unknown-linux-gnu.tar.gz"; \
    fetch yq "$yq_sha" "$github/mikefarah/yq/releases/download/v${YQ_VERSION}/yq_linux_${arch}"; \
    for archive in *.tgz *.txz; do tar -xf "$archive"; done; \
    install -m 0755 -t /usr/local/bin \
      "gh_${GH_VERSION}_linux_${arch}/bin/gh" \
      "linux-${arch}/helm" \
      kubeconform \
      pre-commit \
      "shellcheck-v${SHELLCHECK_VERSION}/shellcheck" \
      "uv-${uname_arch}-unknown-linux-gnu/uv" \
      "uv-${uname_arch}-unknown-linux-gnu/uvx" \
      yq; \
    cd /; \
    rm -rf "$tmp"

# Where `pipx install` and `uv tool install` put commands for the runner user.
# On PATH here, as on GitHub-hosted runners, so later steps find them.
ENV PATH="/home/runner/.local/bin:${PATH}"

# Same user as the base image (uid 1001).
# hadolint ignore=DL3066
USER runner

FROM base AS arc-runner-browser

LABEL org.opencontainers.image.title="arc-runner-browser" \
      org.opencontainers.image.description="arc-runner plus the system libraries for Playwright Chromium and Electron tests"

USER root

# The browsers themselves are left out: a job downloads the version its
# Playwright or Electron release wants. The first two groups are the packages
# Playwright's `install-deps chromium` asks for on Ubuntu 24.04, so compare them
# when the base image moves to another Ubuntu release. Electron also links GTK 3.
# g++ and libboost-dev are for tests that compile C++.
# hadolint ignore=DL3008
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        libasound2t64 \
        libatk-bridge2.0-0t64 \
        libatk1.0-0t64 \
        libatspi2.0-0t64 \
        libcairo2 \
        libcups2t64 \
        libdbus-1-3 \
        libdrm2 \
        libgbm1 \
        libglib2.0-0t64 \
        libnspr4 \
        libnss3 \
        libpango-1.0-0 \
        libx11-6 \
        libxcb1 \
        libxcomposite1 \
        libxdamage1 \
        libxext6 \
        libxfixes3 \
        libxkbcommon0 \
        libxrandr2 \
        \
        fonts-freefont-ttf \
        fonts-ipafont-gothic \
        fonts-liberation \
        fonts-noto-color-emoji \
        fonts-tlwg-loma-otf \
        fonts-unifont \
        fonts-wqy-zenhei \
        libfontconfig1 \
        libfreetype6 \
        xfonts-cyrillic \
        xfonts-scalable \
        xvfb \
        \
        libgtk-3-0t64 \
        xauth \
        xdotool \
        \
        g++ \
        libboost-dev \
    && rm -rf /var/lib/apt/lists/*

# hadolint ignore=DL3066
USER runner

# Last, so that a build without --target gives the plain image.
FROM base AS arc-runner
