#!/bin/bash
set -euo pipefail

# Keep the Xcode setting local to this invocation.
if [[ ! ${PROJECTOR_GRID_BETA:-} =~ ^([0-9]+\.[0-9]+\.[0-9]+)-beta\.([1-9][0-9]*)$ ]]; then
  echo 'Expected PROJECTOR_GRID_BETA=x.y.z-beta.N' >&2
  exit 1
fi
FLUTTER_XCODE_PG_CHANNEL=Beta flutter build macos --release --no-pub \
  --build-name="${BASH_REMATCH[1]}" --build-number="${BASH_REMATCH[2]}" \
  --dart-define="PROJECTOR_GRID_BETA=$PROJECTOR_GRID_BETA"
