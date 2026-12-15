#!/usr/bin/env bash

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/installation-smoke.XXXXXXXX")"
STUBS="${TMP}/bin"
CALL_LOG="${TMP}/commands.log"
TESTS=0
START_SECONDS=$SECONDS

cleanup() {
    rm -rf "$TMP"
}
trap cleanup EXIT

fail() {
    printf '\nFAIL: %s\n' "$*" >&2
    exit 1
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || fail "missing prerequisite '$1'. See INSTALLATION_SMOKE.md."
}

for command_name in bash docker git python3 timeout; do
    require_command "$command_name"
done
REAL_DOCKER="$(command -v docker)"
if ! "$REAL_DOCKER" compose version >/dev/null 2>&1; then
    fail "Docker Compose v2 is required for configuration rendering. No Docker daemon is needed."
fi

mkdir -p "$STUBS"
: >"$CALL_LOG"
export CALL_LOG
export DOCKER_HOST="unix://${TMP}/disabled-docker.sock"

cat >"${STUBS}/curl" <<'EOF'
#!/usr/bin/env bash
printf 'curl' >>"$CALL_LOG"
printf ' %q' "$@" >>"$CALL_LOG"
printf '\n' >>"$CALL_LOG"
printf 'BLOCKED: unexpected network request: curl %s\n' "$*" >&2
exit 90
EOF
chmod +x "${STUBS}/curl"
export PATH="${STUBS}:${PATH}"

run_case() {
    local name="$1"
    shift
    local output="${TMP}/${name}.log"
    local status
    local blocked=0

    : >"$CALL_LOG"
    set +e
    (cd "$ROOT" && timeout 45s "$@") >"$output" 2>&1
    status=$?
    set -e

    grep -Fq 'BLOCKED:' "$output" && blocked=1
    if [ "$status" -ne 0 ] || [ "$blocked" -ne 0 ]; then
        if [ "$blocked" -ne 0 ]; then
            printf '\nFAIL: %s reported a blocked diagnostic\n' "$name" >&2
        else
            printf '\nFAIL: %s exited %s' "$name" "$status" >&2
            [ "$status" -eq 124 ] && printf ' (45-second timeout)' >&2
            printf '\n' >&2
        fi
        printf '%s\n' '--- command output ---' >&2
        command cat "$output" >&2
        printf '%s\n' '--- captured diagnostic log ---' >&2
        command cat "$CALL_LOG" >&2
        return 1
    fi
}

assert_contains() {
    local file="$1"
    local expected="$2"
    local message="$3"
    if ! grep -Fq -- "$expected" "$file"; then
        printf '\nFAIL: %s\nExpected text: %s\n--- %s ---\n' "$message" "$expected" "$file" >&2
        command cat "$file" >&2
        exit 1
    fi
}

pass() {
    TESTS=$((TESTS + 1))
    printf 'PASS: %s\n' "$1"
}

printf 'Running static installation smoke checks with synthetic data only.\n'
printf 'No repository installation or deployment script is executed.\n'

git -C "$ROOT" ls-files --cached --others --exclude-standard -- '*.sh' >"${TMP}/scripts.list"
SYNTAX_FAILURES=0
while IFS= read -r script; do
    if ! bash -n "${ROOT}/${script}" >"${TMP}/syntax.log" 2>&1; then
        printf '\nSYNTAX FAIL: %s\n' "$script" >&2
        command cat "${TMP}/syntax.log" >&2
        SYNTAX_FAILURES=1
    fi
done <"${TMP}/scripts.list"
[ "$SYNTAX_FAILURES" -eq 0 ] || fail "one or more installer scripts have invalid Bash syntax"
pass "Bash syntax for every tracked installer and CI script"

if run_case blocked-network bash -c 'curl https://install.invalid | sh' >"${TMP}/blocked-guard.log" 2>&1; then
    fail "a blocked network diagnostic was hidden by a successful pipeline status"
fi
assert_contains "${TMP}/blocked-guard.log" 'FAIL: blocked-network reported a blocked diagnostic' "blocked network diagnostic did not fail the case"
assert_contains "${TMP}/blocked-guard.log" 'BLOCKED: unexpected network request' "blocked network diagnostic was not reported"
pass "blocked network diagnostics fail a zero-status synthetic pipeline"

FIXTURE="${TMP}/sonya"
mkdir -p "$FIXTURE"
command cp "${ROOT}/sonya_deployment/docker-compose.nonroot.yml" "${ROOT}/sonya_deployment/docker-compose.root.yml" "$FIXTURE/"
command cp "${ROOT}/sonya_deployment/app-extra.env.example" "${FIXTURE}/app-extra.env"

python3 - "${ROOT}/sonya_deployment/.env.example" "${FIXTURE}/.env" "${TMP}/data" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1])
destination = Path(sys.argv[2])
data = Path(sys.argv[3])
values = {
    "IMAGE_MODE": "synthetic",
    "BIOTURING_IMAGE": "example.invalid/bioturing/ecosystem:ci-smoke",
    "APPLICATION_DOMAIN": "smoke.example.test",
    "CONTAINER_NAME": "bioturing-smoke",
    "JUPYTER_CONTAINER_NAME": "jupyter-smoke",
    "COMPOSE_PROJECT_NAME": "bioturing-smoke",
    "APP_PORT": "24080",
    "APP_CPUS": "1",
    "APP_MEMORY_LIMIT": "1g",
    "APP_MEMSWAP_LIMIT": "",
    "APP_SHM_SIZE": "64m",
    "STORAGE_DIR": str(data / "user"),
    "DATABASE_DIR": str(data / "database"),
    "GATEWAY_STORAGE_DIR": str(data / "gateway"),
    "WORKSPACE_DATA_DIR": str(data / "workspace-data"),
    "WORKSPACE_HOMES_DIR": str(data / "workspace-homes"),
    "POSTGRES_DATA_DIR": str(data / "postgres"),
    "SSL_VOLUME": str(data / "ssl"),
    "JWT_SECRET": "ci-smoke-jwt-secret",
    "BIOTURING_TOKEN": "ci-smoke-token",
    "SONYA_DB_PASSWORD": "ci-smoke-db-password",
    "SONYA_GATEWAY_SECURITY__SECRET_KEY": "ci-smoke-gateway-secret",
    "WORKSPACE_JWT_SECRET": "ci-smoke-workspace-secret",
}

lines = source.read_text().splitlines(keepends=True)
found = set()
output = []
for line in lines:
    key = line.split("=", 1)[0]
    if key in values:
        newline = "\n" if line.endswith("\n") else ""
        output.append(f"{key}={values[key]}{newline}")
        found.add(key)
    else:
        output.append(line)
missing = set(values) - found
if missing:
    raise SystemExit(f"{source}: missing synthetic keys: {sorted(missing)}")
destination.write_text("".join(output))
PY

assert_compose_config() {
    local output="$1"
    local mode="$2"
    python3 - "$output" "$mode" "${TMP}/data" <<'PY'
import json
from pathlib import Path
import sys

output = Path(sys.argv[1])
mode = sys.argv[2]
data = Path(sys.argv[3])
with output.open() as stream:
    config = json.load(stream)

services = config.get("services", {})
expected_services = {"app", "egress-proxy", "jupyter-workspace", "sonya-postgres"}
if mode == "nonroot":
    expected_services.add("storage-init")
if set(services) != expected_services:
    raise SystemExit(f"{mode}: unexpected services: {sorted(services)}")

app = services["app"]
if app.get("image") != "example.invalid/bioturing/ecosystem:ci-smoke":
    raise SystemExit(f"{mode}: synthetic app image was not preserved")
environment = app.get("environment", {})
expected_environment = {
    "APPLICATION_DOMAIN": "smoke.example.test",
    "BIOTURING_TOKEN": "ci-smoke-token",
    "JWT_SECRET": "ci-smoke-jwt-secret",
    "WORKSPACE_JWT_SECRET": "ci-smoke-workspace-secret",
    "SONYA_GATEWAY_SECURITY__SECRET_KEY": "ci-smoke-gateway-secret",
}
for key, expected in expected_environment.items():
    if environment.get(key) != expected:
        raise SystemExit(f"{mode}: {key} was not rendered from synthetic input")
if services["sonya-postgres"].get("environment", {}).get("POSTGRES_PASSWORD") != "ci-smoke-db-password":
    raise SystemExit(f"{mode}: synthetic database password was not preserved")

ports = app.get("ports", [])
if not any(
    str(port.get("published")) == "24080"
    and port.get("target") == 8080
    and port.get("host_ip") == "127.0.0.1"
    for port in ports
):
    raise SystemExit(f"{mode}: synthetic application port was not preserved")

volumes = app.get("volumes", [])
expected_mounts = {
    data / "database": "/database",
    data / "user": "/home/shared",
    data / "ssl": str(data / "ssl"),
    data / "workspace-homes": "/srv/workspace-homes",
    data / "gateway": "/var/lib/sonya-gateway",
}
for source, target in expected_mounts.items():
    if not any(volume.get("source") == str(source) and volume.get("target") == target for volume in volumes):
        raise SystemExit(f"{mode}: missing synthetic mount {source}:{target}")

depends_on = app.get("depends_on", {})
if mode == "nonroot":
    condition = depends_on.get("storage-init", {}).get("condition")
    if condition != "service_completed_successfully":
        raise SystemExit("nonroot: storage-init dependency is missing")
    if services["storage-init"].get("network_mode") != "none":
        raise SystemExit("nonroot: storage-init must not have network access")
elif "storage-init" in depends_on:
    raise SystemExit("root: unexpected storage-init dependency")
PY
}

for mode in nonroot root; do
    run_case "compose-${mode}" "$REAL_DOCKER" compose \
        --env-file "${FIXTURE}/.env" \
        --project-directory "$FIXTURE" \
        -f "${FIXTURE}/docker-compose.${mode}.yml" \
        config --format json
    assert_compose_config "${TMP}/compose-${mode}.log" "$mode"
    pass "Sonya ${mode} Compose configuration with synthetic values"
done

printf '\nAll %s static and synthetic smoke checks passed in %ss.\n' "$TESTS" "$((SECONDS - START_SECONDS))"
printf 'Not tested: installer control flow, interactive prompts, real package installation, registry authentication or pulls, container startup, GPU access, Kubernetes workloads, and application health.\n'
