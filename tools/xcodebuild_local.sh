#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CI_DIR="$ROOT/.ci"
HOME_DIR="$CI_DIR/home"
DD_DIR="$CI_DIR/DerivedData"
CACHE_DIR="$CI_DIR/cache"
SPM_DIR="$CI_DIR/swiftpm"

mkdir -p "$HOME_DIR" "$DD_DIR" "$CACHE_DIR" "$SPM_DIR" "$CACHE_DIR/clang-module-cache"

export HOME="$HOME_DIR"
export XDG_CACHE_HOME="$CACHE_DIR"
export CACHEDIR="$CACHE_DIR"
export SWIFTPM_CACHE_DIR="$SPM_DIR"
export SWIFT_PACKAGE_RESOLVER_CACHE_DIR="$SPM_DIR"
export MODULE_CACHE_DIR="$CACHE_DIR/clang-module-cache"
export MODULECACHE_DIR="$CACHE_DIR/clang-module-cache"
export CLANG_MODULE_CACHE_PATH="$CACHE_DIR/clang-module-cache"
export SWIFT_MODULECACHE_PATH="$CACHE_DIR/clang-module-cache"
export SWIFT_MODULECACHE_DIR="$CACHE_DIR/clang-module-cache"

xcodebuild \
  -scheme Atlas \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$DD_DIR" \
  build
