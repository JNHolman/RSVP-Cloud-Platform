#!/usr/bin/env bash
set -Eeuo pipefail
trap 'echo "Acceptance failure at script line $LINENO" >&2' ERR
: "${KUBECONFIG:?isolated kubeconfig required}" "${CLUSTER_NAME:?}" "${APP_IMAGE:?}" "${APP_IMAGE_ID:?}" "${APP_UID:?}" "${APP_GID:?}" "${EVIDENCE:?}" "${GITHUB_SHA:?}"
test "$(kubectl config current-context)" = "kind-$CLUSTER_NAME"
project="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$project/.." && pwd)"
chart="$project/charts/reservation"
namespace=rsvp-lab
kubectl create namespace "$namespace"
kubectl label namespace "$namespace" pod-security.kubernetes.io/enforce=restricted
args=(--set-string "image=$APP_IMAGE" --set-string "version=$GITHUB_SHA" --set "uid=$APP_UID,gid=$APP_GID")
helm lint "$chart" --kube-version 1.36.4 "${args[@]}"
helm template reservation "$chart" --kube-version 1.36.4 -n "$namespace" "${args[@]}" > "$EVIDENCE/reservation-rendered.yaml"
kubectl apply --dry-run=server -n "$namespace" -f "$EVIDENCE/reservation-rendered.yaml" >/dev/null
helm install reservation "$chart" -n "$namespace" "${args[@]}" --wait --timeout 4m
kubectl -n "$namespace" rollout status deployment/reservation --timeout=180s
kubectl -n "$namespace" get pods -l app.kubernetes.io/instance=reservation -o json |
  jq '[.items[] | {name:.metadata.name,node:.spec.nodeName,image:.spec.containers[0].image,pullPolicy:.spec.containers[0].imagePullPolicy,ready:.status.containerStatuses[0].ready,restarts:.status.containerStatuses[0].restartCount,imageID:.status.containerStatuses[0].imageID}]' | tee "$EVIDENCE/reservation-pods.json"
kubectl -n "$namespace" get pods -l app.kubernetes.io/instance=reservation -o json |
  jq -e --arg image "$APP_IMAGE" '
    .items | length == 2 and (map(.spec.nodeName) | unique | length == 2)
    and all(.[]; .spec.containers[0].image == $image
      and .spec.containers[0].imagePullPolicy == "Never"
      and .status.containerStatuses[0].ready == true
      and .status.containerStatuses[0].restartCount == 0
      and (.status.containerStatuses[0].imageID | length > 0))' >/dev/null
jq -r '.[].node' "$EVIDENCE/reservation-pods.json" | while read -r node; do
  docker exec "$node" crictl inspecti "$APP_IMAGE" | jq '{id:.status.id,repoTags:.status.repoTags,repoDigests:.status.repoDigests}' | tee "$EVIDENCE/$node-image.json"
  pod_digest="$(jq -er --arg node "$node" '.[] | select(.node == $node) | .imageID' "$EVIDENCE/reservation-pods.json")"
  jq -e --arg expected "$APP_IMAGE_ID" --arg pod "$pod_digest" '.id == $expected and (.repoDigests | index($pod) != null)' "$EVIDENCE/$node-image.json" >/dev/null
done
echo "Verified two healthy replicas and runtime image identity"
# Read each replica directly, then exercise ClusterIP/DNS from both worker nodes.
mapfile -t pods < <(kubectl -n "$namespace" get pod -l app.kubernetes.io/instance=reservation -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
test "${#pods[@]}" -eq 2
service_ip="$(kubectl -n "$namespace" get service reservation -o jsonpath='{.spec.clusterIP}')"
for pod in "${pods[@]}"; do
  peer="$(printf '%s\n' "${pods[@]}" | grep -Fxv "$pod")"
  peer_ip="$(kubectl -n "$namespace" get pod "$peer" -o jsonpath='{.status.podIP}')"
  for target in 127.0.0.1 "$peer_ip" "$service_ip" reservation.rsvp-lab.svc.cluster.local; do
    prefix="$EVIDENCE/$pod-$target"
    kubectl -n "$namespace" exec "$pod" -- python -c 'import sys,urllib.request; print(urllib.request.urlopen("http://"+sys.argv[1]+":8080/health",timeout=5).read().decode())' "$target" > "$prefix-health.json"
    python "$repo/project-2-ecs-cicd/verify-release-health.py" "$GITHUB_SHA" project4-lab < "$prefix-health.json"
    kubectl -n "$namespace" exec "$pod" -- python -c 'import sys,urllib.request; print(urllib.request.urlopen("http://"+sys.argv[1]+":8080/api/reservations",timeout=5).read().decode())' "$target" > "$prefix-reservations.json"
    python "$repo/project-2-ecs-cicd/verify-reservations.py" fixture < "$prefix-reservations.json"
    jq -e '.reservations == [{"id":1,"event":"Portfolio rehearsal"}]' "$prefix-reservations.json" >/dev/null
  done
done
# The fault release has separate labels/service; it must never receive ready traffic.
helm install reservation-fault "$chart" -n "$namespace" "${args[@]}" --set replicas=1 --set-string fixturePath=/app/missing-project4-fixture.sqlite
fault=""
for _ in $(seq 1 50); do
  fault="$(kubectl -n "$namespace" get pod -l app.kubernetes.io/instance=reservation-fault -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
  if [[ -n "$fault" ]] && kubectl -n "$namespace" get pod "$fault" -o json | jq -e '.status.phase == "Running" and .status.containerStatuses[0].started == true' >/dev/null; then break; fi
  sleep 2
done
test -n "$fault"
kubectl -n "$namespace" get pod "$fault" -o json | jq -e '.status.phase == "Running" and .status.containerStatuses[0].started == true and .status.containerStatuses[0].ready == false' >/dev/null
check_fault() {
  kubectl -n "$namespace" exec "$fault" -- python -c '
import json, urllib.request, urllib.error
for path, expected in (("/health", 200), ("/api/reservations", 503)):
    try:
        response = urllib.request.urlopen("http://127.0.0.1:8080"+path, timeout=5)
    except urllib.error.HTTPError as error:
        response = error
    assert response.status == expected, (path, response.status, expected)
    print(json.dumps({"path":path,"status":response.status,"body":json.loads(response.read())}))
'
  kubectl -n "$namespace" get pod "$fault" -o json | jq -e '.status.containerStatuses[0] | {ready,restartCount,started} | select(.ready == false and .restartCount == 0 and .started == true)'
  kubectl -n "$namespace" get endpointslices -l kubernetes.io/service-name=reservation-fault -o json |
    jq -e '[.items[].endpoints[]? | select(.conditions.ready == true)] | length == 0'
}
check_fault > "$EVIDENCE/fault-before.txt"
sleep 20
check_fault > "$EVIDENCE/fault-after.txt"
kubectl -n "$namespace" get deployment reservation -o json | jq -e '.status.readyReplicas == 2'
echo 'Passed: chart validation, two replicas on different workers, exact release, fixture, service DNS and missing-fixture readiness/liveness separation'
