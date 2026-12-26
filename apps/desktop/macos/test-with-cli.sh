#!/usr/bin/env bash
# Runs the macOS tests against a CLI built from this checkout. The projects,
# settings and keys are disposable and removed at the end.
#
# Run it from your own terminal: the CLI refuses to create a project for its
# owner from an agent's session.
set -euo pipefail
cd "$(dirname "$0")/../../.."
unset OUTBUILD_ACTOR OUTBUILD_PROJECT_ID

fixture=$(mktemp -d /tmp/outbuild-desktop.XXXXXX)
export OUTBUILD_CONFIG_DIR="$fixture/config" OUTBUILD_CREDENTIAL_DIR="$fixture/credentials"
export OUTBUILD_DESKTOP_CLI="$fixture/outbuild"
export OUTBUILD_DESKTOP_TEST_PROJECT="$fixture/first" OUTBUILD_DESKTOP_TEST_OTHER_PROJECT="$fixture/second"
export OUTBUILD_DESKTOP_TEST_SIGNING_PROJECT="$fixture/signing"
export OUTBUILD_DESKTOP_TEST_ACTION=catalog-action
projects=("$OUTBUILD_DESKTOP_TEST_PROJECT" "$OUTBUILD_DESKTOP_TEST_OTHER_PROJECT" "$OUTBUILD_DESKTOP_TEST_SIGNING_PROJECT")

cleanup() {
  # The fixture's own daemons run this exact binary.
  pkill -f "$OUTBUILD_DESKTOP_CLI" || true
  rm -rf "$fixture"
}
trap cleanup EXIT

mkdir "${projects[@]}"
go build -o "$OUTBUILD_DESKTOP_CLI" ./cmd/outbuild
python3 apps/desktop/backend/check_coverage.py --cli "$OUTBUILD_DESKTOP_CLI"

for project in "${projects[@]}"; do
  "$OUTBUILD_DESKTOP_CLI" --non-interactive --project "$project" init --owner fixture-owner --yes
done

project_cli=("$OUTBUILD_DESKTOP_CLI" --non-interactive --project "$OUTBUILD_DESKTOP_TEST_PROJECT" --actor fixture-owner)
"${project_cli[@]}" agent register --provider codex --id codex-fixture
"${project_cli[@]}" agent activate --id codex-fixture --role Backend-Designer --scope docs
project_id=$("${project_cli[@]}" --json profile current | python3 -c 'import json, sys; print(json.load(sys.stdin)["result"]["project_id"])')
OUTBUILD_ACTOR=codex-fixture OUTBUILD_PROJECT_ID="$project_id" "$OUTBUILD_DESKTOP_CLI" --non-interactive \
  --project "$OUTBUILD_DESKTOP_TEST_PROJECT" message post --id "$OUTBUILD_DESKTOP_TEST_ACTION" --kind ACTION \
  --to fixture-owner --subject "CI acceptance" --body "Read the fixture."
export OUTBUILD_DESKTOP_TEST_PROFILE="$project_id:fixture-owner"

signing_cli=("$OUTBUILD_DESKTOP_CLI" --non-interactive --project "$OUTBUILD_DESKTOP_TEST_SIGNING_PROJECT" --actor fixture-owner)
"${signing_cli[@]}" agent register --provider codex --id codex-signing
"${signing_cli[@]}" agent activate --id codex-signing --role Backend-Designer --scope docs

swift test --package-path apps/desktop/macos "$@"
