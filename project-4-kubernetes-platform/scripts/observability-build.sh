#!/usr/bin/env bash
set -Eeuo pipefail
: "${APP_IMAGE:?}" "${APP_IMAGE_ID:?}" "${APP_UID:?}" "${APP_GID:?}" "${GITHUB_SHA:?}" "${GITHUB_ENV:?}" "${EVIDENCE:?}" "${RUNNER_TEMP:?}"
project="$(cd "$(dirname "$0")/.." && pwd)"
ev="$EVIDENCE/observability"
mkdir -p "$ev"
# The base image has already passed all Phase 2 inventory/config checks.
test "$(docker inspect "$APP_IMAGE" --format '{{.Id}}')" = "$(sed -n 's/^docker_reported_id=//p' "$EVIDENCE/app-image.txt")"
test "$APP_IMAGE_ID" = "$(sed -n 's/^config_id=//p' "$EVIDENCE/app-image.txt")"
image="rsvp-project4-observability:$GITHUB_SHA"
ctx="$RUNNER_TEMP/observability-build"
mkdir -p "$ctx"
cp "$project/observability/Dockerfile" "$project/observability/telemetry.py" "$project/locks/observability-python.lock" "$ctx/"
docker build --pull=false --build-arg "LAB_BASE=$APP_IMAGE" -t "$image" "$ctx" 2>&1 | tee "$ev/build.txt"
docker image inspect "$image" --format '{{.Id}}' > "$ev/docker-image-id.txt"
docker image inspect "$APP_IMAGE" --format '{{json .RootFS.Layers}}' > "$ev/base-layers.json"
docker image inspect "$image" --format '{{json .RootFS.Layers}}' > "$ev/derived-layers.json"
jq -e --slurpfile base "$ev/base-layers.json" 'length > ($base[0]|length) and .[:($base[0]|length)]==$base[0]' "$ev/derived-layers.json" >/dev/null
docker run --rm --network none --entrypoint pip "$image" freeze > "$ev/python-packages.txt"
docker run --rm --network none --entrypoint dpkg-query "$image" -W > "$ev/os-packages.txt"
diff -u "$project/locks/app-os-inventory.tsv" "$ev/os-packages.txt"
# Exact union; reject changed base versions and any unreviewed extras.
python3 - "$project/locks/app-python.lock" "$project/locks/observability-python.lock" "$ev/python-packages.txt" <<'PY'
import re,sys
from pathlib import Path
def read(path):
    result={}
    for line in Path(path).read_text().splitlines():
        name,version=line.split()[0].split("==")
        key=re.sub("[-_.]+","-",name).lower()
        assert key not in result,result
        result[key]=version
    return result
base,added,actual=map(read,sys.argv[1:])
assert all(base[k]==added[k] for k in base.keys()&added.keys())
assert actual==base|added,(actual,base|added)
print("Exact base + SHA-256-locked telemetry package inventories verified")
PY
test "$(docker run --rm --network none --entrypoint id "$image" -u)" = "$APP_UID"
test "$(docker run --rm --network none --entrypoint id "$image" -g)" = "$APP_GID"
docker run --rm --network none --entrypoint pip "$image" check
archive="$RUNNER_TEMP/project4-observability-app.tar"
docker image save --platform linux/amd64 --output "$archive" "$image"
config_path="$(tar -xOf "$archive" manifest.json | jq -er 'select(length==1) | .[0].Config')"
id="sha256:$(tar -xOf "$archive" "$config_path" | sha256sum | awk '{print $1}')"
[[ "$id" =~ ^sha256:[a-f0-9]{64}$ ]]
printf "%s\n" "$id" > "$ev/image-id.txt"
sha256sum "$archive" > "$ev/app-archive.sha256"
printf 'OBS_IMAGE=%s\nOBS_IMAGE_ID=%s\n' "$image" "$id" >> "$GITHUB_ENV"
