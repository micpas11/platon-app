#!/usr/bin/env bash
# Generate Platon.xcodeproj from project.yml using XcodeGen.
# Runs on macOS only (CI or a Mac). Requires Homebrew for the install step.
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen not found — installing via Homebrew..."
  brew install xcodegen
fi

xcodegen generate
echo "Generated Platon.xcodeproj."
xcodebuild -list -project Platon.xcodeproj
