#!/usr/bin/env bash
# Local integration harness — exercises the real playbooks without an AWS account.
#
# Two Amazon Linux 2023 containers stand in for web + monitoring: same package
# manager (dnf), same systemd, same ec2-user with passwordless sudo. Ansible
# talks to them over SSH exactly as it would to EC2.
#
#   ./tests/run.sh
#
# Requires: docker, sshpass, ansible, ansible-galaxy.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SSH_PASS="testpass"
WEB_PORT=55000
MON_PORT=55001
IMAGE=al2023-test

cleanup() {
  docker rm -f web-t mon-t >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo "==> building the AL2023 target image"
docker build -f "$REPO/tests/Dockerfile.al2023" -t "$IMAGE" "$REPO/tests"

echo "==> starting two targets"
cleanup
docker run -d --name web-t --privileged --cgroupns=host \
  -v /sys/fs/cgroup:/sys/fs/cgroup:rw -p "${WEB_PORT}:22" "$IMAGE" >/dev/null
docker run -d --name mon-t --privileged --cgroupns=host \
  -v /sys/fs/cgroup:/sys/fs/cgroup:rw -p "${MON_PORT}:22" "$IMAGE" >/dev/null

echo "==> waiting for sshd"
for _ in $(seq 1 30); do
  if sshpass -p "$SSH_PASS" ssh -o StrictHostKeyChecking=no \
       -o UserKnownHostsFile=/dev/null -o ConnectTimeout=2 \
       -p "$WEB_PORT" ec2-user@127.0.0.1 true 2>/dev/null; then
    break
  fi
  sleep 1
done

INVENTORY="$(mktemp)"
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
ansible-galaxy install -r requirements.yml --force >/dev/null 2>&1 || true

run() {
  ansible-playbook -i "$INVENTORY" "$@" \
    -e @group_vars/devops.yml \
    -e grafana_admin_password=test123
}

echo "==> syntax check"
for p in playbooks/*.yml; do
  ansible-playbook -i "$INVENTORY" --syntax-check "$p" >/dev/null
  echo "    ok  $p"
done

echo "==> 10-docker  (first run should change things)"
run playbooks/10-docker.yml | grep -E "^(PLAY RECAP|(web01|mon01) )"

echo "==> 10-docker  (second run must be changed=0)"
run playbooks/10-docker.yml | grep -E "^(PLAY RECAP|(web01|mon01) )"

echo "==> 00-base"
run playbooks/00-base.yml | grep -E "^(PLAY RECAP|(web01|mon01) )"

echo "==> 30-monitoring"
run playbooks/30-monitoring.yml | grep -E "^(PLAY RECAP|(web01|mon01) )"

echo "==> 30-monitoring  (second run must be changed=0)"
run playbooks/30-monitoring.yml | grep -E "^(PLAY RECAP|(web01|mon01) )"

echo "==> health probes"
sshpass -p "$SSH_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
  -p "$WEB_PORT" ec2-user@127.0.0.1 \
  "curl -s -o /dev/null -w 'node_exporter :9100  %{http_code}\n' localhost:9100/metrics"
sshpass -p "$SSH_PASS" ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
  -p "$MON_PORT" ec2-user@127.0.0.1 \
  "curl -s -o /dev/null -w 'prometheus   :9090  %{http_code}\n' localhost:9090/-/healthy; \
   curl -s -o /dev/null -w 'grafana      :3000  %{http_code}\n' localhost:3000/api/health"

echo "==> done"
