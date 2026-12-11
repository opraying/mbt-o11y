#!/usr/bin/env bash
# MoonBit toolchain & local-registry environment for opraying/o11y.
# Usage: source scripts/setup-env.sh

SETUP_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export PATH="${HOME}/.moon/bin:${PATH}"
unset MOON_REGISTRY_API MOONCAKES_REGISTRY

if [[ -z "${MOON_HOME:-}" && -d "${SETUP_REPO_ROOT}/../../mbt-platforms/local-registry/moon-home" ]]; then
  export MOON_HOME="$(cd "${SETUP_REPO_ROOT}/../../mbt-platforms/local-registry/moon-home" && pwd)"
fi
