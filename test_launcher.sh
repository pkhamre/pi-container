#!/usr/bin/env bash
set -euo pipefail
export PIDS_LIMIT=256

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT
mkdir -p "$TEST_DIR/bin" "$TEST_DIR/home" "$TEST_DIR/workspace"
printf '%s\n' '[user]' '  name = Test User' '  email = test@example.com' > "$TEST_DIR/home/.gitconfig"
mkdir -p "$TEST_DIR/home/.kube"
printf '%s\n' 'apiVersion: v1' > "$TEST_DIR/home/.kube/config"
mkdir -p "$TEST_DIR/home/.config/git" "$TEST_DIR/home/.ssh"
printf '%s\n' '[user]' '  signingkey = test-key' > "$TEST_DIR/home/.config/git/config"
printf '%s\n' 'github.com ssh-ed25519 test-host-key' > "$TEST_DIR/home/.ssh/known_hosts"

cat > "$TEST_DIR/bin/podman" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == info ]]; then
  echo true
  exit 0
fi
printf '%s\n' "$@" > "$ARGS_FILE"
umask > "$ARGS_FILE.umask"
EOF
cat > "$TEST_DIR/bin/docker" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$ARGS_FILE"
umask > "$ARGS_FILE.umask"
EOF
chmod +x "$TEST_DIR/bin/podman" "$TEST_DIR/bin/docker"

ARGS_FILE="$TEST_DIR/args" HOME="$TEST_DIR/home" PATH="$TEST_DIR/bin:$PATH" \
  PI_WORKSPACE="$TEST_DIR/workspace" "$ROOT_DIR/bin/pi-container" --memory 2g --cpus 2 --pids-limit 512 \
  --kubeconfig "$TEST_DIR/home/.kube/config" \
  --version "quoted argument"

grep -Fx -- 'run' "$TEST_DIR/args"
grep -F -- "$TEST_DIR/home/.pi-container/state:/app/.pi:rw,Z" "$TEST_DIR/args"
if grep -Eq '/run/secrets|--add-host' "$TEST_DIR/args"; then
  echo "launcher must not mount secrets or add host gateway mappings" >&2
  exit 1
fi
[[ ! -e "$TEST_DIR/home/.pi-container/secrets" ]]
grep -F -- "$TEST_DIR/workspace:/workspace:rw,Z" "$TEST_DIR/args"
grep -F -- "$TEST_DIR/home/.gitconfig:/app/.gitconfig:ro,Z" "$TEST_DIR/args"
grep -F -- "$TEST_DIR/home/.config/git/config:/app/.config/git/config:ro,Z" "$TEST_DIR/args"
grep -F -- "$TEST_DIR/home/.kube/config:/run/kubeconfig:ro,Z" "$TEST_DIR/args"
grep -Fx -- 'KUBECONFIG=/run/kubeconfig' "$TEST_DIR/args"
grep -Fx -- '--read-only' "$TEST_DIR/args"
grep -F -- '--tmpfs' "$TEST_DIR/args"
grep -Fx -- '--cap-drop=ALL' "$TEST_DIR/args"
grep -Fx -- '--security-opt=no-new-privileges' "$TEST_DIR/args"
grep -Fx -- '--memory=2g' "$TEST_DIR/args"
grep -Fx -- '--cpus=2' "$TEST_DIR/args"
grep -Fx -- '--pids-limit=512' "$TEST_DIR/args"
grep -Fx -- '--ulimit' "$TEST_DIR/args"
grep -Fx -- 'core=0' "$TEST_DIR/args"
grep -Fx -- '0077' "$TEST_DIR/args.umask"
grep -Fx -- '--userns=keep-id' "$TEST_DIR/args"
if grep -Fxq -- '--yolo' "$TEST_DIR/args"; then
  echo "launcher must not inject --yolo" >&2
  exit 1
fi
grep -Fx -- '--version' "$TEST_DIR/args"
grep -Fx -- 'quoted argument' "$TEST_DIR/args"

if HOME="$TEST_DIR/home" PATH="$TEST_DIR/bin:$PATH" PI_WORKSPACE="$TEST_DIR/workspace" \
  "$ROOT_DIR/bin/pi-container" --memory >/dev/null 2>&1; then
  echo "expected missing --memory value to fail" >&2
  exit 1
fi

if HOME="$TEST_DIR/home" PATH="$TEST_DIR/bin:$PATH" PI_WORKSPACE="$TEST_DIR/workspace" \
  HTTPS_PROXY='http://user:password@example.test:8080' "$ROOT_DIR/bin/pi-container" >/dev/null 2>&1; then
  echo "expected proxy credentials to fail" >&2
  exit 1
fi

ARGS_FILE="$TEST_DIR/docker-args" HOME="$TEST_DIR/home" PATH="$TEST_DIR/bin:$PATH" \
  CONTAINER_ENGINE=docker PI_WORKSPACE="$TEST_DIR/workspace" "$ROOT_DIR/bin/pi-container" --version
grep -Fx -- '--read-only' "$TEST_DIR/docker-args"
grep -Fx -- '--pids-limit=256' "$TEST_DIR/docker-args"
grep -Fx -- 'core=0' "$TEST_DIR/docker-args"
if grep -Eq '/run/kubeconfig|KUBECONFIG=' "$TEST_DIR/docker-args"; then
  echo "kubeconfig must not be mounted without --kubeconfig" >&2
  exit 1
fi
if HOME="$TEST_DIR/home" PATH="$TEST_DIR/bin:$PATH" PI_WORKSPACE="$TEST_DIR/not-a-directory" \
  "$ROOT_DIR/bin/pi-container" >/dev/null 2>&1; then
  echo "expected invalid workspace to fail" >&2
  exit 1
fi

expect_launcher_failure() {
  local expected="$1" output
  shift
  rm -f "$TEST_DIR/rejected-args"
  if output="$(ARGS_FILE="$TEST_DIR/rejected-args" HOME="$TEST_DIR/home" PATH="$TEST_DIR/bin:$PATH" \
    PI_WORKSPACE="$TEST_DIR/workspace" "$ROOT_DIR/bin/pi-container" "$@" 2>&1)"; then
    echo "expected launcher validation to fail: $*" >&2
    exit 1
  fi
  [[ ! -e "$TEST_DIR/rejected-args" && "$output" == *"$expected"* ]] || {
    echo "expected rejection before engine run ($expected), got: $output" >&2
    exit 1
  }
}
expect_launcher_failure "--host-access has been removed" --host-access
for invalid in 0 -1 1.5 invalid ""; do
  expect_launcher_failure "must be a positive integer" --pids-limit "$invalid"
done
for option in --pids-limit --kubeconfig; do
  expect_launcher_failure "$option requires" "$option"
done
for invalid in "" "$TEST_DIR/missing" "$TEST_DIR/home/.kube"; do
  expect_launcher_failure "kubeconfig" --kubeconfig "$invalid"
done
for name in "config:invalid" "config,invalid"; do
  cp "$TEST_DIR/home/.kube/config" "$TEST_DIR/$name"
  expect_launcher_failure "must not contain colons or commas" --kubeconfig "$TEST_DIR/$name"
done
cp "$TEST_DIR/home/.kube/config" "$TEST_DIR/config with spaces"
(
  cd "$TEST_DIR"
  ARGS_FILE="$TEST_DIR/relative-args" HOME="$TEST_DIR/home" PATH="$TEST_DIR/bin:$PATH" \
    PIDS_LIMIT=300 KUBECONFIG="$TEST_DIR/home/.kube/config" PI_WORKSPACE="$TEST_DIR/workspace" \
    "$ROOT_DIR/bin/pi-container" --kubeconfig "config with spaces" --version
)
grep -Fx -- "$TEST_DIR/config with spaces:/run/kubeconfig:ro,Z" "$TEST_DIR/relative-args"
grep -Fx -- '--pids-limit=300' "$TEST_DIR/relative-args"
ARGS_FILE="$TEST_DIR/no-kube-args" HOME="$TEST_DIR/home" PATH="$TEST_DIR/bin:$PATH" \
  KUBECONFIG="$TEST_DIR/home/.kube/config" PI_WORKSPACE="$TEST_DIR/workspace" \
  "$ROOT_DIR/bin/pi-container" --version
if grep -Eq '/run/kubeconfig|KUBECONFIG=' "$TEST_DIR/no-kube-args"; then
  echo "host KUBECONFIG must not implicitly mount credentials" >&2
  exit 1
fi
PIDS_LIMIT=invalid expect_launcher_failure "must be a positive integer"
SSH_AUTH_SOCK= expect_launcher_failure "requires SSH_AUTH_SOCK" --ssh-agent

# Agent forwarding is explicitly opt-in and passes only the socket into the container.
mkdir -p "$TEST_DIR/agent"
# Create a Unix socket for the launcher's validation check.
python3 - "$TEST_DIR/agent/sock" <<'PY'
import socket, sys
s = socket.socket(socket.AF_UNIX)
s.bind(sys.argv[1])
PY
ARGS_FILE="$TEST_DIR/ssh-agent-args" HOME="$TEST_DIR/home" PATH="$TEST_DIR/bin:$PATH" \
  SSH_AUTH_SOCK="$TEST_DIR/agent/sock" PI_WORKSPACE="$TEST_DIR/workspace" \
  "$ROOT_DIR/bin/pi-container" --ssh-agent --version
grep -F -- "$TEST_DIR/agent/sock:/run/ssh-agent.sock" "$TEST_DIR/ssh-agent-args"
grep -Fx -- 'SSH_AUTH_SOCK=/run/ssh-agent.sock' "$TEST_DIR/ssh-agent-args"
grep -Fx -- "$TEST_DIR/home/.ssh/known_hosts:/app/.ssh/known_hosts:ro,Z" "$TEST_DIR/ssh-agent-args"

SECRETS_DIR="$TEST_DIR/home/.pi-container/secrets"
mkdir -p "$SECRETS_DIR"
printf '%s\n' 'dummy-context7-key' > "$SECRETS_DIR/context7_api_key"
printf '%s\n' 'unrelated' > "$SECRETS_DIR/openai_api_key"
ARGS_FILE="$TEST_DIR/context7-args" HOME="$TEST_DIR/home" PATH="$TEST_DIR/bin:$PATH" \
  PI_WORKSPACE="$TEST_DIR/workspace" "$ROOT_DIR/bin/pi-container" --version
[[ "$(grep -F /run/secrets "$TEST_DIR/context7-args")" == \
  "$SECRETS_DIR/context7_api_key:/run/secrets/context7_api_key:ro,Z" ]] || {
  echo "launcher must mount exactly the Context7 key file" >&2
  exit 1
}
if grep -Eq 'CONTEXT7_API_KEY|dummy-context7-key' "$TEST_DIR/context7-args"; then
  echo "launcher must not pass the Context7 key via engine arguments" >&2
  exit 1
fi

rm "$SECRETS_DIR/context7_api_key"
mkdir "$SECRETS_DIR/context7_api_key"
expect_launcher_failure "Context7 key must be a readable file"
mv "$SECRETS_DIR/context7_api_key" "$SECRETS_DIR/invalid-directory"
python3 - "$SECRETS_DIR" <<'PY'
from pathlib import Path
import sys
root = Path(sys.argv[1])
(root / "context7_api_key").symlink_to(root / "missing")
PY
expect_launcher_failure "Context7 key must be a readable file"

for suffix in ':invalid' ',invalid'; do
  key_home="$TEST_DIR/home$suffix"
  mkdir -p "$key_home/.pi-container/secrets"
  printf '%s\n' 'dummy-context7-key' > "$key_home/.pi-container/secrets/context7_api_key"
  if output="$(ARGS_FILE="$TEST_DIR/rejected-args" HOME="$key_home" PATH="$TEST_DIR/bin:$PATH" \
    PI_WORKSPACE="$TEST_DIR/workspace" "$ROOT_DIR/bin/pi-container" --version 2>&1)"; then
    echo "expected Context7 key path with invalid mount delimiters to fail" >&2
    exit 1
  fi
  [[ ! -e "$TEST_DIR/rejected-args" && "$output" == *"Context7 key path must not contain"* ]]
done

echo "launcher checks passed"
