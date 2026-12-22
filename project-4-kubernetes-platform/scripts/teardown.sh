#!/usr/bin/env bash
set -Eeuo pipefail
: "${CLUSTER_NAME:?}" "${KUBECONFIG:?}" "${EVIDENCE:?}"
[[ "$CLUSTER_NAME" =~ ^rsvp-p4-[0-9]+-[0-9]+$ ]]
mkdir -p "$EVIDENCE"
exec > >(tee "$EVIDENCE/teardown.txt") 2>&1
trap 'echo "Teardown failure at line $LINENO" >&2' ERR
# Recover any frozen node from the labelled run before API cleanup.
while IFS= read -r node; do
  if [[ "$(docker inspect "$node" --format '{{.State.Paused}}' 2>/dev/null || true)" == true ]]; then
    timeout 20s docker unpause "$node" || echo "Frozen node recovery incomplete; cluster deletion will retry"
  fi
done < <(docker ps -aq --filter "label=io.x-k8s.kind.cluster=$CLUSTER_NAME")
# Quiesce only workloads and node services in this run's private cluster.
if [[ -f "$KUBECONFIG" ]] && [[ "$(kubectl config current-context 2>/dev/null)" == "kind-$CLUSTER_NAME" ]]; then
  kubectl -n argocd scale statefulset argocd-application-controller --replicas=0 >/dev/null 2>&1 || true
  kubectl delete namespace rsvp-observability argocd rsvp-gitops rsvp-lab rsvp-policy-probes cilium-test-1 --ignore-not-found --wait=true --timeout=60s || echo "Workload cleanup did not complete; proceeding with node cleanup"
  kubectl -n kube-system delete daemonset cilium --ignore-not-found --wait=true --timeout=60s || echo "Cilium shutdown did not complete; proceeding with node cleanup"
fi
# Remove only the run-labelled private Git daemon before deleting kind.
git_name="$CLUSTER_NAME-git"
if [[ "$(docker inspect "$git_name" --format '{{index .Config.Labels "project4.git.cluster"}}' 2>/dev/null || true)" == "$CLUSTER_NAME" ]]; then
  timeout 30s docker rm -f "$git_name" || echo "Git daemon removal failed; final check will catch it"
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
test -z "$(docker ps -aq --filter "label=project4.git.cluster=$CLUSTER_NAME")"
test -z "$(docker ps -aq --filter "name=^/$git_name$")"
echo "Verified: run-scoped Git daemon absent"
echo "Verified: named kind cluster and all labelled node containers absent; temporary kubeconfig removed"
