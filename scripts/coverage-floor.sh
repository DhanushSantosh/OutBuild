#!/usr/bin/env bash
# scripts/coverage-floor.sh fails CI if any package's go test statement
# coverage drops below its recorded floor.
#
# Floors are ratcheted from real, measured coverage -- not aspirational
# targets -- each one set a deliberate buffer below the number actually
# measured on dev when it was added, so ordinary fluctuation (a new test
# added elsewhere, a trivial helper extracted) doesn't false-positive while
# a real regression (a package quietly losing its tests, a big change
# landing untested) still gets caught. See docs/backlog.md's "Test / CI
# infrastructure" entry and the codebase-hardness audit that prompted this
# script for the reasoning.
#
# internal/authority is deliberately absent from FLOORS: its meaningful
# coverage only exists against a real PostgreSQL backend (most of its
# mutation paths are `t.Skip`-guarded without one), which this unit-only
# run never provides. ci.yml's postgres-integration job checks it
# separately, against real DB-backed numbers, right after running it.
#
# internal/releaseverify is likewise absent: its real regression tests
# download a genuine published release and hit Sigstore's public network
# infrastructure, gated behind an exact tag in OUTBUILD_TEST_LIVE_RELEASE_VERIFY (see
# that package's test file) so a bare `go test ./...` stays fast and
# network-free. ci.yml's security job can read the fixture tag from repo settings and runs this
# package's tests directly instead of relying on a coverage floor here.
#
# Packages with no test files or no statements at all (thin main-package
# wrappers, pure data/type packages) are absent from FLOORS on purpose --
# there is nothing a coverage percentage could mean for them.
set -euo pipefail

declare -A FLOORS=(
  [github.com/DhanushSantosh/OutBuild/cmd/outbuild-server]=5
  [github.com/DhanushSantosh/OutBuild/internal/acpclient]=60
  [github.com/DhanushSantosh/OutBuild/internal/app]=45
  [github.com/DhanushSantosh/OutBuild/internal/buildinfo]=15
  [github.com/DhanushSantosh/OutBuild/internal/claudepath]=70
  [github.com/DhanushSantosh/OutBuild/internal/claudeserve]=55
  [github.com/DhanushSantosh/OutBuild/internal/claudetail]=65
  [github.com/DhanushSantosh/OutBuild/internal/codexserve]=60
  [github.com/DhanushSantosh/OutBuild/internal/controlplane]=55
  [github.com/DhanushSantosh/OutBuild/internal/daemon]=30
  [github.com/DhanushSantosh/OutBuild/internal/doctor]=50
  [github.com/DhanushSantosh/OutBuild/internal/draftstore]=70
  [github.com/DhanushSantosh/OutBuild/internal/durablefs]=90
  [github.com/DhanushSantosh/OutBuild/internal/failure]=55
  [github.com/DhanushSantosh/OutBuild/internal/identity]=35
  [github.com/DhanushSantosh/OutBuild/internal/interactiveserve]=70
  [github.com/DhanushSantosh/OutBuild/internal/localcache]=30
  [github.com/DhanushSantosh/OutBuild/internal/mcp]=35
  [github.com/DhanushSantosh/OutBuild/internal/onboarding]=80
  [github.com/DhanushSantosh/OutBuild/internal/opencodeclient]=55
  [github.com/DhanushSantosh/OutBuild/internal/personalauthority]=55
  [github.com/DhanushSantosh/OutBuild/internal/projection]=5
  [github.com/DhanushSantosh/OutBuild/internal/projectlifecycle]=55
  [github.com/DhanushSantosh/OutBuild/internal/protocol]=60
  [github.com/DhanushSantosh/OutBuild/internal/remote]=40
  [github.com/DhanushSantosh/OutBuild/internal/runtimeinit]=60
  [github.com/DhanushSantosh/OutBuild/internal/service]=55
  [github.com/DhanushSantosh/OutBuild/internal/sessionbind]=65
  [github.com/DhanushSantosh/OutBuild/internal/store]=18
  [github.com/DhanushSantosh/OutBuild/internal/terminallaunch]=40
  [github.com/DhanushSantosh/OutBuild/internal/tui]=60
  [github.com/DhanushSantosh/OutBuild/internal/worker]=45
)

if output=$(go test -cover ./... 2>&1); then
  printf '%s\n' "$output"
else
  status=$?
  printf '%s\n' "$output"
  echo "::error::go test -cover ./... failed with exit code $status"
  exit "$status"
fi

failed=0
declare -A MEASURED=()
while IFS= read -r line; do
  case "$line" in
    ok\ *coverage:*'% of statements') ;;
    *) continue ;;
  esac
  pkg=$(awk '{print $2}' <<<"$line")
  pct=$(grep -oE 'coverage: [0-9.]+%' <<<"$line" | grep -oE '[0-9.]+')
  floor="${FLOORS[$pkg]:-}"
  [ -z "$floor" ] && continue
  MEASURED["$pkg"]=1
  below=$(awk -v p="$pct" -v f="$floor" 'BEGIN{print (p+0 < f+0) ? 1 : 0}')
  if [ "$below" = "1" ]; then
    echo "::error::$pkg coverage ${pct}% is below its floor of ${floor}%"
    failed=1
  fi
done <<<"$output"

for pkg in "${!FLOORS[@]}"; do
  if [ -z "${MEASURED[$pkg]:-}" ]; then
    echo "::error::$pkg has no coverage measurement for its required floor of ${FLOORS[$pkg]}%"
    failed=1
  fi
done

exit "$failed"
