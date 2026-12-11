#!/usr/bin/env bash
# Local integration harness — exercises the real playbooks without an AWS account.
#
# Two Amazon Linux 2023 containers stand in for web + monitoring: same package
# manager (dnf), same systemd, same ec2-user with passwordless sudo. Ansible
# talks to them over SSH exactly as it would to EC2.
#
#   ./tests/run.sh
#
# Requires: docker, sshpass, ansible, and the collections in ansible/requirements.yml.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SSH_PASS="testpass"
IMAGE=devops-final-project-test:local
TEST_DIR="$(mktemp -d)"
WEB_CONTAINER="devops-test-web-$$"
MON_CONTAINER="devops-test-mon-$$"

cleanup() {
  docker rm -f "$WEB_CONTAINER" "$MON_CONTAINER" >/dev/null 2>&1 || true
  rm -f "$TEST_DIR/inventory.yml"
  rmdir "$TEST_DIR"
}
trap cleanup EXIT

echo "==> building the AL2023 target image"
docker build -f "$REPO/tests/Dockerfile.al2023" -t "$IMAGE" "$REPO/tests"

echo "==> starting two targets"
docker run -d --name "$WEB_CONTAINER" --privileged --cgroupns=host \
  -v /sys/fs/cgroup:/sys/fs/cgroup:rw -p '127.0.0.1::22' "$IMAGE" >/dev/null
docker run -d --name "$MON_CONTAINER" --privileged --cgroupns=host \
  -v /sys/fs/cgroup:/sys/fs/cgroup:rw -p '127.0.0.1::22' "$IMAGE" >/dev/null
WEB_PORT="$(docker port "$WEB_CONTAINER" 22/tcp | cut -d: -f2)"
MON_PORT="$(docker port "$MON_CONTAINER" 22/tcp | cut -d: -f2)"

test_ssh() {
  local port="$1"
  shift
  sshpass -p "$SSH_PASS" ssh -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null -o ConnectTimeout=2 \
    -p "$port" ec2-user@127.0.0.1 "$@"
}

echo "==> waiting for sshd"
for port in "$WEB_PORT" "$MON_PORT"; do
  for _ in $(seq 1 30); do
    if test_ssh "$port" true 2>/dev/null; then
      break
    fi
    sleep 1
  done
  test_ssh "$port" true
done

INVENTORY="$TEST_DIR/inventory.yml"
cat > "$INVENTORY" <<EOF
all:
  vars:
    ansible_user: ec2-user
    ansible_password: ${SSH_PASS}
    ansible_become_password: ${SSH_PASS}
  children:
    web:
      hosts:
        web01:
          ansible_host: 127.0.0.1
          ansible_port: ${WEB_PORT}
    monitoring:
      hosts:
        mon01:
          ansible_host: 127.0.0.1
          ansible_port: ${MON_PORT}
EOF

cd "$REPO/ansible"
ansible-inventory -i "$INVENTORY" --graph | grep -E 'web01|mon01'

run() {
  ansible-playbook -i "$INVENTORY" "$@" \
    -e @inventory/group_vars/all.yml \
    -e grafana_admin_password=test123
}

check_recap() {
  local playbook="$1"
  local expected_changes="$2"
  local recap
  recap="$(run "$playbook")" || {
    printf '%s\n' "$recap"
    return 1
  }
  printf '%s\n' "$recap" | grep -E '^(PLAY RECAP|(web01|mon01) +:)'
  if [ "$expected_changes" = zero ]; then
    for host in web01 mon01; do
      printf '%s\n' "$recap" | grep -E "^$host +: .*changed=0 +unreachable=0 +failed=0" >/dev/null
    done
  fi
}

echo "==> syntax check"
for p in playbooks/*.yml; do
  ansible-playbook -i "$INVENTORY" --syntax-check "$p" >/dev/null
  echo "    ok  $p"
done

echo "==> 10-docker  (first run should change things)"
check_recap playbooks/10-docker.yml any

echo "==> 10-docker  (second run must be changed=0)"
check_recap playbooks/10-docker.yml zero

echo "==> 00-base"
check_recap playbooks/00-base.yml any

echo "==> 30-monitoring"
check_recap playbooks/30-monitoring.yml any

echo "==> 30-monitoring  (second run must be changed=0)"
check_recap playbooks/30-monitoring.yml zero

echo "==> health probes"
test_ssh "$WEB_PORT" "curl -fsS -o /dev/null -w 'node_exporter :9100  %{http_code}\n' localhost:9100/metrics"
test_ssh "$MON_PORT" \
  "curl -fsS -o /dev/null -w 'prometheus   :9090  %{http_code}\n' localhost:9090/-/healthy && \
   curl -fsS -o /dev/null -w 'grafana      :3000  %{http_code}\n' localhost:3000/api/health"

echo "==> done"
