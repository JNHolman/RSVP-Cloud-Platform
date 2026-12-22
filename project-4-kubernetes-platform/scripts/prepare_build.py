"""Create a temporary lab Dockerfile from the unchanged Project 2 source."""
import re
import sys
from pathlib import Path

source, target, base, locks = sys.argv[1:]
if not re.fullmatch(r"python:3\.12\.15-slim-trixie@sha256:[0-9a-f]{64}", base):
    raise SystemExit("Unexpected Python base reference")
upgrades = Path(locks, "debian-upgrades.lock").read_text().splitlines()
if not upgrades or not all(re.fullmatch(r"[a-z0-9.+-]+(?::amd64)?=[a-zA-Z0-9.+:~_-]+", item) for item in upgrades):
    raise SystemExit("Invalid Debian upgrade lock")
if len(upgrades) != len(set(upgrades)):
    raise SystemExit("Duplicate Debian upgrade pin")
dockerfile = Path(source).read_text()
replacements = {
    "FROM python:3.12.15-slim-trixie": f"FROM {base}",
    "apt-get upgrade -y": "apt-get install -y --no-install-recommends " + " ".join(upgrades),
    "RUN pip install --no-cache-dir -r requirements.txt": (
        "RUN --mount=type=bind,from=project4-locks,source=app-python.lock,target=/tmp/project4-app-python.lock "
        "pip install --no-cache-dir --only-binary=:all: -r requirements.txt -r /tmp/project4-app-python.lock "
        "&& pip check"
    ),
}
for old, new in replacements.items():
    if dockerfile.count(old) != 1:
        raise SystemExit(f"Project 2 Dockerfile changed: expected one occurrence of {old!r}")
    dockerfile = dockerfile.replace(old, new)
Path(target).write_text(dockerfile)
