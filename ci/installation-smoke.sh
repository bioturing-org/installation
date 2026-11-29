#!/usr/bin/env bash

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ORIGINAL_PATH="$PATH"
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

for command_name in bash base64 docker git openssl python3 timeout; do
    require_command "$command_name"
done
REAL_DOCKER="$(command -v docker)"
REAL_BASE64="$(command -v base64)"
export REAL_DOCKER REAL_BASE64
if ! "$REAL_DOCKER" compose version >/dev/null 2>&1; then
    fail "Docker Compose v2 is required for configuration rendering. No Docker daemon is needed."
fi

mkdir -p "$STUBS" "${TMP}/docker-config"
: >"$CALL_LOG"
export CALL_LOG
export DOCKER_CONFIG="${TMP}/docker-config"
export DOCKER_HOST="unix://${TMP}/disabled-docker.sock"

cat >"${STUBS}/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo' >>"$CALL_LOG"
printf ' %q' "$@" >>"$CALL_LOG"
printf '\n' >>"$CALL_LOG"
EOF

cat >"${STUBS}/curl" <<'EOF'
#!/usr/bin/env bash
printf 'curl' >>"$CALL_LOG"
printf ' %q' "$@" >>"$CALL_LOG"
printf '\n' >>"$CALL_LOG"
case " $* " in
    *" https://get.docker.com "*) exit 0 ;;
    *) printf 'BLOCKED: unexpected network request: curl %s\n' "$*" >&2; exit 90 ;;
esac
EOF

cat >"${STUBS}/base64" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [ "${1:-}" = "-w" ] && [ "${2:-}" = "0" ]; then
    shift 2
    if [ "$#" -eq 1 ]; then
        "$REAL_BASE64" <"$1" | tr -d '\n'
    else
        "$REAL_BASE64" | tr -d '\n'
    fi
else
    exec "$REAL_BASE64" "$@"
fi
EOF

cat >"${STUBS}/helm" <<'EOF'
#!/usr/bin/env bash
printf 'helm' >>"$CALL_LOG"
printf ' %q' "$@" >>"$CALL_LOG"
printf '\n' >>"$CALL_LOG"
EOF

cat >"${STUBS}/microk8s" <<'EOF'
#!/usr/bin/env bash
printf 'microk8s' >>"$CALL_LOG"
printf ' %q' "$@" >>"$CALL_LOG"
printf '\n' >>"$CALL_LOG"
EOF

cat >"${STUBS}/id" <<'EOF'
#!/usr/bin/env bash
if [ "$#" -eq 1 ] && [ "$1" = "-u" ]; then
    printf '0\n'
    exit 0
fi
printf 'BLOCKED: unexpected id invocation\n' >&2
exit 90
EOF

cat >"${STUBS}/chown" <<'EOF'
#!/usr/bin/env bash
printf 'chown' >>"$CALL_LOG"
printf ' %q' "$@" >>"$CALL_LOG"
printf '\n' >>"$CALL_LOG"
EOF

cat >"${STUBS}/ss" <<'EOF'
#!/usr/bin/env bash
# No synthetic listener is present.
exit 0
EOF

cat >"${STUBS}/docker" <<'EOF'
#!/usr/bin/env bash
printf 'docker' >>"$CALL_LOG"
printf ' %q' "$@" >>"$CALL_LOG"
printf '\n' >>"$CALL_LOG"
case "${1:-}" in
    compose)
        case "${2:-}" in
            version|config) exec "$REAL_DOCKER" "$@" ;;
        esac
        ;;
    image)
        [ "${2:-}" = "inspect" ] && exit 1
        ;;
    network)
        [ "${2:-}" = "inspect" ] && exit 1
        ;;
    ps)
        exit 0
        ;;
esac
printf 'BLOCKED: unexpected Docker operation: docker %s\n' "$*" >&2
exit 90
EOF

chmod +x "${STUBS}"/*
export PATH="${STUBS}:${ORIGINAL_PATH}"

run_case() {
    local name="$1"
    shift
    local output="${TMP}/${name}.log"
    local status

    : >"$CALL_LOG"
    set +e
    (cd "$ROOT" && timeout 45s "$@") >"$output" 2>&1
    status=$?
    set -e

    if [ "$status" -ne 0 ]; then
        printf '\nFAIL: %s exited %s' "$name" "$status" >&2
        [ "$status" -eq 124 ] && printf ' (45-second timeout)' >&2
        printf '\n--- command output ---\n' >&2
        command cat "$output" >&2
        printf '\n--- mocked command log ---\n' >&2
        command cat "$CALL_LOG" >&2
        exit 1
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

assert_not_contains() {
    local file="$1"
    local unexpected="$2"
    local message="$3"
    if grep -Fq -- "$unexpected" "$file"; then
        printf '\nFAIL: %s\nUnexpected text: %s\n--- %s ---\n' "$message" "$unexpected" "$file" >&2
        command cat "$file" >&2
        exit 1
    fi
}

pass() {
    TESTS=$((TESTS + 1))
    printf 'PASS: %s\n' "$1"
}

printf 'Running installation smoke tests with synthetic data only.\n'
printf 'Docker and Kubernetes mutations, network installs, registry logins, and GPU operations are mocked.\n'

SYNTAX_FAILURES=0
while IFS= read -r script; do
    if ! bash -n "${ROOT}/${script}" >"${TMP}/syntax.log" 2>&1; then
        printf '\nSYNTAX FAIL: %s\n' "$script" >&2
        command cat "${TMP}/syntax.log" >&2
        SYNTAX_FAILURES=1
    fi
done < <(git -C "$ROOT" ls-files --cached --others --exclude-standard -- '*.sh')
[ "$SYNTAX_FAILURES" -eq 0 ] || fail "one or more installer scripts have invalid Bash syntax"
pass "Bash syntax for every tracked installer and CI script"

mkdir -p "${TMP}/docker/"{user,app,ssl}
run_docker_case() {
    local name="$1"
    local script="$2"
    run_case "$name" bash "$script" <<EOF
ci-smoke-token
${TMP}/docker/user
${TMP}/docker/app
${TMP}/docker/ssl
smoke.example.test
ci-admin
ci-smoke-password
ci-smoke-password
n
8080
8443
n
n
ci-smoke
C.UTF-8
C.UTF-8
EOF
    assert_contains "$CALL_LOG" 'registry.bioturing.com/apps/bioturing-ecosystem-cpu:ci-smoke' "$name did not select the synthetic CPU image"
    assert_contains "$CALL_LOG" '--name bioturing-cpu' "$name did not render the CPU container"
    assert_not_contains "$CALL_LOG" '--gpus all' "CPU-only Docker smoke unexpectedly requested GPUs"
}

if [ -f /etc/lsb-release ]; then
    run_docker_case docker-documented ./install.docker.sh
    assert_contains "$CALL_LOG" 'sudo apt-get update' "documented Ubuntu Docker entrypoint did not reach package setup"
    pass "documented Docker entrypoint through Ubuntu CPU installation with host commands mocked"
    run_docker_case docker-rhel ./docker/rhel.sh
    assert_contains "$CALL_LOG" 'sudo yum update -y' "RHEL Docker path did not reach package setup"
    pass "RHEL Docker CPU installation with host commands mocked"
else
    run_docker_case docker-documented ./install.docker.sh
    assert_contains "$CALL_LOG" 'sudo yum update -y' "documented RHEL Docker entrypoint did not reach package setup"
    pass "documented Docker entrypoint through RHEL CPU installation with host commands mocked"
    run_docker_case docker-ubuntu ./docker/ubuntu.sh
    assert_contains "$CALL_LOG" 'sudo apt-get update' "Ubuntu Docker path did not reach package setup"
    pass "Ubuntu Docker CPU installation with host commands mocked"
fi

printf 'synthetic certificate\n' >"${TMP}/tls.crt"
printf 'synthetic private key\n' >"${TMP}/tls.key"
run_case k8s-vanilla bash ./install.k8s.sh <<EOF
vanilla
n
ci-smoke-token
smoke.example.test
ci-admin
ci-smoke-password
ci-smoke-chart
C.UTF-8
C.UTF-8
5Gi
5Gi
1Gi
n
${TMP}/tls.crt
${TMP}/tls.key
ci-smoke
EOF
assert_contains "$CALL_LOG" 'helm install --wait --generate-name nvidia/gpu-operator' "Vanilla Kubernetes path did not render GPU operator setup"
assert_contains "$CALL_LOG" 'helm upgrade --install' "Vanilla Kubernetes path did not render Helm installation"
assert_contains "$CALL_LOG" '--namespace ci-smoke' "Vanilla Kubernetes path did not preserve the namespace"
assert_contains "$CALL_LOG" 'secret.server.certificate=c3ludGhldGljIGNlcnRpZmljYXRl' "Vanilla Kubernetes path lost the certificate content"
assert_contains "$CALL_LOG" 'bioturing/ecosystem --version ci-smoke-chart' "Vanilla Kubernetes path did not preserve the chart version"
pass "documented Kubernetes entrypoint through vanilla Helm installation with commands mocked"

run_case k8s-microk8s bash ./install.k8s.sh <<EOF
microk8s
n
ci-smoke-token
smoke.example.test
ci-admin
ci-smoke-password
ci-smoke-chart
C.UTF-8
C.UTF-8
5Gi
5Gi
1Gi
y
ci-smoke
EOF
assert_contains "$CALL_LOG" 'microk8s enable gpu' "MicroK8s path did not render GPU setup"
assert_contains "$CALL_LOG" 'microk8s helm3 upgrade --install' "MicroK8s path did not render Helm installation"
assert_contains "$CALL_LOG" 'secret.server.useletsencrypt=true' "MicroK8s path did not preserve the Let\'s Encrypt choice"
assert_contains "$CALL_LOG" '--namespace ci-smoke' "MicroK8s path did not preserve the namespace"
pass "documented Kubernetes entrypoint through MicroK8s installation with commands mocked"

SONYA="${TMP}/sonya"
mkdir -p "$SONYA"
for file in prepare_sonya.sh validate_sonya.sh deploy_sonya.sh \
    prepare_bioenginex.sh deploy_bioenginex.sh bioenginex.env \
    docker-compose.nonroot.yml docker-compose.root.yml; do
    command cp "${ROOT}/sonya_deployment/${file}" "${SONYA}/${file}"
done
command cp "${ROOT}/sonya_deployment/.env.example" "${SONYA}/.env"
command cp "${ROOT}/sonya_deployment/app-extra.env.example" "${SONYA}/app-extra.env"

python3 - "$SONYA" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])
data = root.parent / "data"
values = {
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
}

def replace(path, replacements):
    lines = path.read_text().splitlines(keepends=True)
    found = set()
    output = []
    for line in lines:
        key = line.split("=", 1)[0]
        if key in replacements:
            newline = "\n" if line.endswith("\n") else ""
            output.append(f"{key}={replacements[key]}{newline}")
            found.add(key)
        else:
            output.append(line)
    missing = set(replacements) - found
    if missing:
        raise SystemExit(f"{path}: missing synthetic keys: {sorted(missing)}")
    path.write_text("".join(output))

replace(root / ".env", values)
replace(root / "bioenginex.env", {
    "BIOENGINEX_SHARED_VOLUME": values["STORAGE_DIR"],
    "BIOENGINEX_DATA_VOLUME": values["STORAGE_DIR"] + "/bioenginex",
    "BIOENGINEX_HTTP_PORT": "35576",
    "BIOENGINEX_RPC_PORT": "35577",
})
PY
mkdir -p "${TMP}/data/ssl"

run_case sonya-prepare bash "${SONYA}/prepare_sonya.sh" <<'EOF'
1
EOF
assert_contains "${TMP}/sonya-prepare.log" 'PREPARE DONE (mode: nonroot)' "Sonya preparation did not finish"
pass "Sonya preparation in a disposable directory with real Compose rendering"

run_case sonya-validate bash "${SONYA}/validate_sonya.sh"
assert_contains "${TMP}/sonya-validate.log" 'RESULT: READY for deploy_sonya.sh' "Sonya synthetic preflight is not ready"
pass "Sonya read-only preflight with synthetic configuration"

run_case sonya-dry-run env MODE=1 bash "${SONYA}/deploy_sonya.sh"
assert_contains "${TMP}/sonya-dry-run.log" 'This dry-run changed NOTHING on the server.' "Sonya deployment dry-run did not finish"
assert_contains "${TMP}/sonya-dry-run.log" 'bioturing/bioturing-ecosystem12:8.0.10' "Sonya dry-run did not render the selected image"
pass "Sonya documented deployment dry-run without starting containers"

run_case bioenginex-prepare bash "${SONYA}/prepare_bioenginex.sh"
assert_contains "${TMP}/bioenginex-prepare.log" 'PREPARE BIOENGINEX DONE' "BioEngineX preparation did not finish"
run_case bioenginex-dry-run bash "${SONYA}/deploy_bioenginex.sh" <<'EOF'
1
EOF
assert_contains "${TMP}/bioenginex-dry-run.log" 'DRY-RUN' "BioEngineX dry-run did not finish"
assert_contains "${TMP}/bioenginex-dry-run.log" 'bioturing/bioenginex:2.0.2' "BioEngineX dry-run did not render the configured image"
pass "BioEngineX preparation and deployment dry-run without GPU or network access"

printf '\nAll %s installation smoke checks passed in %ss.\n' "$TESTS" "$((SECONDS - START_SECONDS))"
printf 'Not tested: real package installation, registry authentication or pulls, container startup, GPU access, Kubernetes workloads, and application health.\n'
