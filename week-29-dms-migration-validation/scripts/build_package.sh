#!/usr/bin/env bash
# Build the Lambda package. pymysql and pg8000 are not in the runtime.
#
# The zip lands in terraform/environments/dev/build because a remote HCP run
# uploads only the root module directory.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(dirname "$HERE")"
BUILD="$ROOT/terraform/environments/dev/build"

rm -rf "$BUILD"; mkdir -p "$BUILD"

# pymysql is pure Python, so no --platform wheel to match. psycopg2 needed one
# and a build without it imports locally and fails in AWS.
python -m pip install --quiet --disable-pip-version-check --target "$BUILD" "pymysql>=1.1.0" "pg8000>=1.31.0"
cp "$ROOT/src/writer/handler.py" "$BUILD/handler.py"

rm -rf "$BUILD/bin"
find "$BUILD" -name 'RECORD' -path '*.dist-info*' -delete 2>/dev/null || true
find "$BUILD" -name '__pycache__' -type d -prune -exec rm -rf {} + 2>/dev/null || true

python - "$BUILD" <<'INNER'
import os, sys
b = sys.argv[1]
for need in ("handler.py", "pymysql", "pg8000"):
    if not os.path.exists(os.path.join(b, need)):
        sys.exit("MISSING FROM PACKAGE: %s" % need)
print("    handler.py, pymysql and pg8000 present")
INNER
du -sh "$BUILD" | awk '{print "==> package: " $1}'

# The RDS CA bundle, imported as a DMS certificate.
#
# MySQL endpoints do not accept ssl_mode = require -- AWS's own table marks it
# "Not supported" for MySQL while PostgreSQL accepts it. The secure MySQL modes
# are verify-ca and verify-full, and both need a CA certificate. Fetched at
# build time rather than committed: it is AWS's file, and it rotates.
CERT="$ROOT/terraform/environments/dev/rds-global-bundle.pem"
curl -fsS -o "$CERT" https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem
grep -q "BEGIN CERTIFICATE" "$CERT" || { echo "CA bundle did not download"; exit 1; }
echo "==> RDS CA bundle: $(grep -c 'BEGIN CERTIFICATE' "$CERT") certificates"
