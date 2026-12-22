#!/usr/bin/env bash
set -Eeuo pipefail
: "${CLUSTER_NAME:?}" "${KUBECONFIG:?}" "${EVIDENCE:?}"
[[ "$CLUSTER_NAME" =~ ^rsvp-p4-[0-9]+-[0-9]+$ ]]
mkdir -p "$EVIDENCE"
exec > >(tee "$EVIDENCE/teardown.txt") 2>&1
trap 'echo "Teardown failure at line $LINENO" >&2' ERR
# Quiesce only workloads and node services in this run's private cluster.
if [[ -f "$KUBECONFIG" ]] && [[ "$(kubectl config current-context 2>/dev/null)" == "kind-$CLUSTER_NAME" ]]; then
  kubectl delete namespace rsvp-lab cilium-test-1 --ignore-not-found --wait=true --timeout=60s || echo "Workload cleanup did not complete; proceeding with node cleanup"
  kubectl -n kube-system delete daemonset cilium --ignore-not-found --wait=true --timeout=60s || echo "Cilium shutdown did not complete; proceeding with node cleanup"
fi
mapfile -t nodes < <(docker ps -q --filter "label=io.x-k8s.kind.cluster=$CLUSTER_NAME")
for node in "${nodes[@]}"; do
  timeout 40s docker exec "$node" systemctl stop kubelet containerd || echo "Node service stop incomplete; deletion will retry"
done
for attempt in 1 2 3; do
  if timeout 90s kind delete cluster --name "$CLUSTER_NAME" --kubeconfig "$KUBECONFIG"; then
    break
  fi
  echo "Cluster deletion attempt $attempt failed; retrying"
  sleep 5
done
clusters="$(kind get clusters)"
if grep -Fxq "$CLUSTER_NAME" <<< "$clusters"; then
  echo "Cluster survived deletion"; exit 1
fi
remaining="$(docker ps -aq --filter "label=io.x-k8s.kind.cluster=$CLUSTER_NAME")"
test -z "$remaining"
rm -f -- "$KUBECONFIG"
test ! -e "$KUBECONFIG"
echo "Verified: named kind cluster and all labelled node containers absent; temporary kubeconfig removed"
