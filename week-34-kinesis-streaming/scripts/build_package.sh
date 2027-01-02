#!/usr/bin/env bash
# Stage the Lambda package. The transform is pure stdlib, so this is a copy.
#
# It lands in terraform/environments/dev/build because a remote HCP run
# uploads only the root module directory -- anything above it never resolves.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(dirname "$HERE")"
BUILD="$ROOT/terraform/environments/dev/build"

rm -rf "$BUILD"; mkdir -p "$BUILD"
cp "$ROOT/src/transform/handler.py" "$BUILD/handler.py"

python - "$BUILD" <<'INNER'
import os, sys
b = sys.argv[1]
p = os.path.join(b, "handler.py")
if not os.path.exists(p):
    sys.exit("MISSING FROM PACKAGE: handler.py")
src = open(p, encoding="utf-8").read()
for need in ("def handler", "ProcessingFailed", "TRANSFORM_MODE"):
    if need not in src:
        sys.exit("PACKAGE IS NOT THE TRANSFORM: %s absent" % need)
print("    handler.py staged, both modes present")
INNER
