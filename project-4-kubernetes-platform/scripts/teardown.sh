#!/usr/bin/env bash
set -euo pipefail
: "${CLUSTER_NAME:?}" "${KUBECONFIG:?}" "${EVIDENCE:?}"
# Only this workflow's unique local cluster is eligible for deletion.
[[ "$CLUSTER_NAME" =~ ^rsvp-p4-[0-9]+-[0-9]+$ ]]
mkdir -p "$EVIDENCE"
{
  kind delete cluster --name "$CLUSTER_NAME" --kubeconfig "$KUBECONFIG"
  clusters="$(kind get clusters)"
  if grep -Fxq "$CLUSTER_NAME" <<< "$clusters"; then
    echo "Cluster survived deletion"; exit 1
  fi
  remaining="$(docker ps -aq --filter "label=io.x-k8s.kind.cluster=$CLUSTER_NAME")"
  test -z "$remaining"
  rm -f -- "$KUBECONFIG"
  echo "Verified: named kind cluster and all labelled node containers absent; temporary kubeconfig removed"
} | tee "$EVIDENCE/teardown.txt"
