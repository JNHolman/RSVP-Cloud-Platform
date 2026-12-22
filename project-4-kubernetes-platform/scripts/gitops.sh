#!/usr/bin/env bash
# Argo CD manages the workload from a private, read-only lab Git remote.
set -Eeuo pipefail
trap 'echo "GitOps acceptance failure at line $LINENO" >&2' ERR
: "${KUBECONFIG:?}" "${CLUSTER_NAME:?}" "${EVIDENCE:?}" "${GITHUB_SHA:?}" "${APP_IMAGE:?}" "${APP_IMAGE_ID:?}" "${APP_UID:?}" "${APP_GID:?}" "${RUNNER_TEMP:?}"
[[ "$CLUSTER_NAME" =~ ^rsvp-p4-[0-9]+-[0-9]+$ ]]
test "$(kubectl config current-context)" = "kind-$CLUSTER_NAME"
project="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$project/.." && pwd)"
namespace=rsvp-gitops
app=reservation-gitops
root="$RUNNER_TEMP/$CLUSTER_NAME-gitops"
work="$root/work"
bare="$root/repos/desired.git"
git_name="$CLUSTER_NAME-git"
argo_image=quay.io/argoproj/argocd:v3.6.7@sha256:a7a33ec4006a976e962585ba7333777e5c065ba92e7860b4d5f8a91f6e826910
redis_image=docker.io/library/redis:8.6.4-alpine@sha256:2cc044fc5a07c9b701f8f1255a309ae9ad7856e694ac03513bf3648c01e40763
chart="$RUNNER_TEMP/project4-tools/argo-cd-10.20.13.tgz"
mkdir -p "$work" "$root/repos" "$EVIDENCE/gitops"
ev="$EVIDENCE/gitops"
# Capture the Helm archive pin, dependency images and exact render image set.
printf '%s\n' "$argo_image" "$redis_image" > "$ev/allowed-images.txt"
helm template argocd "$chart" -n argocd --kube-version 1.36.4 -f "$project/gitops/argocd-values.yaml" > "$root/argocd-rendered.yaml"
awk '/^[[:space:]]*image:/{print $2}' "$root/argocd-rendered.yaml" | tr -d '"' | sort -u > "$ev/rendered-images.txt"
test -s "$ev/rendered-images.txt"
if grep -Ev '@sha256:[a-f0-9]{64}$' "$ev/rendered-images.txt"; then exit 1; fi
diff -u <(sort -u "$ev/allowed-images.txt") "$ev/rendered-images.txt"
kubectl apply -f "$project/gitops/scope.yaml"
kubectl apply -f "$project/network/$namespace.yaml"
# Install bootstrap components only. No workload chart is installed via kubectl/Helm in this namespace.
helm install argocd "$chart" -n argocd -f "$project/gitops/argocd-values.yaml" --wait --timeout 6m
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=180s
kubectl -n argocd rollout status deployment/argocd-repo-server --timeout=180s
kubectl -n argocd rollout status deployment/argocd-redis --timeout=180s
kubectl -n argocd get pods -o json | jq '[.items[] | {name:.metadata.name,phase:.status.phase,images:[.spec.containers[].image],containers:[.status.containerStatuses[]? | {name,imageID,ready,restartCount}]}]' > "$ev/argocd-pods.json"
# Actual permissions, not just AppProject restrictions.
sa=system:serviceaccount:argocd:argocd-application-controller
{
  kubectl auth can-i create deployments.apps -n "$namespace" --as="$sa"
  kubectl auth can-i patch services -n "$namespace" --as="$sa"
  for check in 'create deployments.apps default' 'get secrets rsvp-gitops' 'create clusterroles.rbac.authorization.k8s.io default' 'patch networkpolicies.networking.k8s.io rsvp-gitops'; do
    read -r verb resource ns <<< "$check"
    if kubectl auth can-i "$verb" "$resource" -n "$ns" --as="$sa"; then
      echo "Unexpected controller permission: $check"; exit 1
    fi
    echo "Denied: $check"
  done
} | tee "$ev/controller-rbac.txt"
# Create an actual Git history from the checked-out chart and verified local image.
git init --bare --initial-branch=lab "$bare"
touch "$bare/git-daemon-export-ok"
git -C "$work" init --initial-branch=lab
git -C "$work" config user.name 'Project 4 GitOps lab'
git -C "$work" config user.email 'project4@example.invalid'
git -C "$work" config commit.gpgsign false
mkdir "$work/chart"
cp -R "$project/charts/reservation/." "$work/chart/"
cp "$project/gitops/values-gitops.yaml" "$work/chart/values-gitops.yaml"
printf 'image: "%s"\nversion: "%s"\nuid: %s\ngid: %s\n' "$APP_IMAGE" "$GITHUB_SHA" "$APP_UID" "$APP_GID" > "$work/chart/values-runtime.yaml"
printf '%s\n' "$GITHUB_SHA" > "$work/source-commit.txt"
git -C "$work" add .
git -C "$work" commit -m 'Deploy verified RSVP image with two replicas'
git -C "$work" push "$bare" lab
# Argo CD repository is readable only from the runner's kind Docker network.
docker run -d --name "$git_name" --label "project4.git.cluster=$CLUSTER_NAME" --network kind   --read-only --cap-drop ALL --security-opt no-new-privileges   -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0=/repos/desired.git   -v "$root/repos:/repos:ro" --entrypoint git "$argo_image"   daemon --listen=0.0.0.0 --port=9418 --base-path=/repos --strict-paths --disable=receive-pack --forbid-override=receive-pack /repos/desired.git
git_ip="$(docker inspect "$git_name" --format '{{.NetworkSettings.Networks.kind.IPAddress}}')"
python3 - "$git_ip" <<'PY'
import ipaddress, sys
ip = ipaddress.ip_address(sys.argv[1])
assert ip.version == 4 and ip.is_private and not ip.is_loopback
PY
git_url="git://$git_ip:9418/desired.git"
docker inspect "$git_name" --format '{{json .HostConfig.PortBindings}}' | jq -e '. == null or length == 0' >/dev/null
docker inspect "$git_name" --format '{{json .Mounts}}' | jq -e 'any(.[]; .Destination == "/repos" and .RW == false)' >/dev/null
for _ in $(seq 1 12); do
  if git ls-remote "$git_url" refs/heads/lab > "$ev/remote-head.txt"; then break; fi
  sleep 2
done
rev1="$(git -C "$work" rev-parse HEAD)"
test "$(awk '{print $1}' "$ev/remote-head.txt")" = "$rev1"
if git -C "$work" push "$git_url" HEAD:refs/heads/forbidden; then echo 'Unexpected Git write access'; exit 1; fi
test -z "$(git --git-dir="$bare" for-each-ref refs/heads/forbidden)"
# Verify the repo-server Pod itself can read the private source.
kubectl -n argocd exec deployment/argocd-repo-server -- git ls-remote "$git_url" refs/heads/lab > "$ev/reposerver-remote-head.txt"
test "$(awk '{print $1}' "$ev/reposerver-remote-head.txt")" = "$rev1"
printf 'private_network=kind\nport_bindings=none\nrepository_mount=read-only\nnetwork_push=denied\nreposerver_read=verified\n' > "$ev/git-isolation.txt"
record_history() {
  git -C "$work" log --format='%H %P %s' --reverse > "$ev/git-history.txt"
  git --git-dir="$bare" bundle create "$ev/desired-state.bundle" --all
}
record_history
# Preserve only typed status information, never free-text messages or repository credentials.
app_status() {
  local name="$1" out="$2"
  kubectl -n argocd get application "$name" -o json |
    jq '{name:.metadata.name,project:.spec.project,destination:.spec.destination,
      sync:{status:.status.sync.status,revision:.status.sync.revision},
      health:.status.health.status, reconciledAt:.status.reconciledAt,
      conditions:[.status.conditions[]? | {type,lastTransitionTime,
        categories: [(.message // "" | ascii_downcase) as $m |
          (if ($m|test("failed to load target state|generate manifests|manifest generation")) then "target-state" else empty end),
          (if ($m|test("failed to load live state|cluster cache|failed to sync cluster")) then "live-state" else empty end),
          (if ($m|test("forbidden|unauthorized|permission denied|not permitted")) then "authorization" else empty end),
          (if ($m|test("failed to list refs|failed to resolve|repository not|git ls-remote|unable to connect")) then "git-source" else empty end),
          (if ($m|test("connection refused|timed out|deadline exceeded|dial tcp|unavailable")) then "transport" else empty end),
          (if ($m|test("helm template|helm.*error|template:")) then "rendering" else empty end),
          (if ($m|test("failed to get cluster|cluster.*not found|not configured")) then "cluster-registration" else empty end),
          (if ($m|test("failed to get server version|discovery|api resources")) then "api-discovery" else empty end),
          (if ($m|test("namespace.*not found|namespaces.*forbidden")) then "namespace-discovery" else empty end)],
        forbidden:(try (.message | capture("cannot (?<verb>[a-z]+) resource .(?<resource>[a-zA-Z0-9./_-]+). in API group .(?<group>[a-zA-Z0-9./_-]*).") // null) catch null),
        known:(if (.message // "" | contains("image must be the locally built commit-tagged Project 4 image")) then "expected-chart-guard" else null end)}],
      operation:{phase:.status.operationState.phase,startedAt:.status.operationState.startedAt,finishedAt:.status.operationState.finishedAt,
        automated:.status.operationState.operation.initiatedBy.automated,revision:.status.operationState.syncResult.revision},
      resources:[.status.resources[]? | {group,kind,namespace,name,status,health:.health.status}]}' > "$out"
}
wait_app() {
  local expected="$1" label="$2" require_operation="$3"
  local out="$ev/$label.json"
  for attempt in $(seq 1 60); do
    app_status "$app" "$out"
    if jq -e --arg revision "$expected" --arg operation "$require_operation" '
      .sync.status == "Synced" and .sync.revision == $revision and .health == "Healthy"
      and ([.conditions[]?.type] | index("ComparisonError") == null)
      and ($operation == "no" or (.operation.phase == "Succeeded" and .operation.automated == true and .operation.revision == $revision))' "$out" >/dev/null; then
      echo "Argo CD $label: Synced/Healthy at $expected"
      return 0
    fi
    if [[ "$label" == initial && "$attempt" -ge 12 ]] && jq -e '[.conditions[].type] | index("ComparisonError") != null' "$out" >/dev/null; then break; fi
    sleep 3
  done
  echo "Argo CD did not converge: $label"; cat "$out"; return 1
}
check_replicas() {
  local n="$1"
  kubectl -n "$namespace" get deployment "$app" -o json |
    jq -e --argjson n "$n" '.spec.replicas == $n and .status.readyReplicas == $n and .status.availableReplicas == $n and .status.observedGeneration >= .metadata.generation' >/dev/null
}
publish() {
  git -C "$work" push "$bare" lab
  record_history
  local head
  head="$(git -C "$work" rev-parse HEAD)"
  kubectl -n argocd exec deployment/argocd-repo-server -- git ls-remote "$git_url" refs/heads/lab > "$ev/remote-$head.txt"
  test "$(awk '{print $1}' "$ev/remote-$head.txt")" = "$head"
}
# Only bootstrap the declarative Argo CD Application; repo revisions drive workload changes.
sed "s|__LAB_REPOSITORY__|$git_url|g" "$project/gitops/application.yaml" > "$root/application.yaml"
kubectl apply -f "$root/application.yaml"
wait_app "$rev1" initial yes
check_replicas 2
# Negative project-scope test: target outside the authorized namespace.
kubectl -n argocd get application "$app" -o json |
  jq 'del(.status,.metadata) + {metadata:{name:"reservation-denied",namespace:"argocd"}} | .spec.destination.namespace="default" | .spec.source.helm.releaseName="reservation-denied"' |
  kubectl create -f -
for _ in $(seq 1 30); do
  app_status reservation-denied "$ev/project-denied.json"
  if jq -e '[.conditions[].type] | index("InvalidSpecError") != null' "$ev/project-denied.json" >/dev/null; then break; fi
  sleep 2
done
jq -e '[.conditions[].type] | index("InvalidSpecError") != null' "$ev/project-denied.json" >/dev/null
test -z "$(kubectl -n default get deploy reservation-denied --ignore-not-found -o name)"
kubectl -n argocd delete application reservation-denied --wait=true
echo 'AppProject rejected destination outside rsvp-gitops'
# Out-of-band drift: explicitly observe the changed replica count, then self-heal.
old_started="$(jq -r '.operation.startedAt' "$ev/initial.json")"
sleep 2
kubectl -n "$namespace" patch deployment "$app" --type=merge -p '{"spec":{"replicas":1}}' -o json |
  jq -e '{generation:.metadata.generation,replicas:.spec.replicas} | select(.replicas == 1)' > "$ev/drift-injected.json"
for _ in $(seq 1 60); do
  app_status "$app" "$ev/drift-healed.json"
  if check_replicas 2 && jq -e --arg revision "$rev1" --arg previous "$old_started" '
    .sync.status == "Synced" and .sync.revision == $revision and .health == "Healthy" and
    .operation.automated == true and .operation.phase == "Succeeded" and .operation.startedAt != $previous' "$ev/drift-healed.json" >/dev/null; then break; fi
  sleep 3
done
check_replicas 2
jq -e --arg revision "$rev1" --arg previous "$old_started" '.sync.status=="Synced" and .sync.revision==$revision and .health=="Healthy" and .operation.automated==true and .operation.phase=="Succeeded" and .operation.startedAt!=$previous' "$ev/drift-healed.json" >/dev/null
echo 'Argo CD self-healed observed live drift without a Git revision change'
# Real desired-state revision: scale to one and add a Git-tracked marker.
sed -i 's/^replicas: 2$/replicas: 1/' "$work/chart/values-gitops.yaml"
cp "$project/gitops/revision-marker.yaml" "$work/chart/templates/gitops-marker.yaml"
git -C "$work" add chart
git -C "$work" commit -m 'Change desired replicas and add tracked ConfigMap'
rev2="$(git -C "$work" rev-parse HEAD)"
publish
wait_app "$rev2" changed yes
check_replicas 1
kubectl -n "$namespace" get configmap gitops-revision-marker -o json | jq -e '{name:.metadata.name,state:.data.state} | select(.state=="revision-two")' > "$ev/marker-created.json"
# Git revert, not imperative app rollback. Argo CD prunes the removed resource.
git -C "$work" revert --no-edit "$rev2"
rev3="$(git -C "$work" rev-parse HEAD)"
git -C "$work" diff --quiet "$rev1" "$rev3"
publish
wait_app "$rev3" reverted yes
check_replicas 2
test -z "$(kubectl -n "$namespace" get configmap gitops-revision-marker --ignore-not-found -o name)"
echo 'Tracked ConfigMap pruned automatically after Git revert' | tee "$ev/prune.txt"
# Malformed desired state must not replace a working deployment.
kubectl -n "$namespace" get deployment "$app" -o json | jq '{uid:.metadata.uid,generation:.metadata.generation,image:.spec.template.spec.containers[0].image}' > "$ev/pre-invalid-deployment.json"
sed -i 's/^image: .*/image: "invalid-image"/' "$work/chart/values-runtime.yaml"
git -C "$work" add chart/values-runtime.yaml
git -C "$work" commit -m 'Exercise invalid desired-state chart guard'
rev4="$(git -C "$work" rev-parse HEAD)"
# Independently prove the exact Git working tree fails the intended chart guard.
if helm template "$app" "$work/chart" -n "$namespace" --kube-version 1.36.4 -f "$work/chart/values-gitops.yaml" -f "$work/chart/values-runtime.yaml" > "$root/invalid-render.txt" 2>&1; then
  echo 'Invalid chart unexpectedly rendered'; exit 1
fi
grep -Fq 'image must be the locally built commit-tagged Project 4 image' "$root/invalid-render.txt"
printf 'revision=%s\nchart_guard=verified\n' "$rev4" > "$ev/invalid-chart-guard.txt"
publish
# Explicitly invalidate the manifest cache for the negative test. This is a
# comparison refresh, not a manual sync or a mutation of the managed workload.
kubectl -n argocd annotate application "$app" argocd.argoproj.io/refresh=hard --overwrite
printf 'hard_refresh_requested=true\nmanual_sync=false\n' > "$ev/invalid-refresh.txt"
for _ in $(seq 1 60); do
  app_status "$app" "$ev/invalid-revision.json"
  if kubectl -n argocd get application "$app" -o json |
    jq -e '.status.conditions[]? | select(.type=="ComparisonError") | .message | contains("image must be the locally built commit-tagged Project 4 image")' >/dev/null; then break; fi
  sleep 3
done
app_status "$app" "$ev/invalid-revision.json"
if ! jq -e 'any(.conditions[]?; .type=="ComparisonError" and .known=="expected-chart-guard")' "$ev/invalid-revision.json" >/dev/null; then
  echo 'Argo CD did not observe the intended invalid revision'; cat "$ev/invalid-revision.json"; exit 1
fi
check_replicas 2
kubectl -n "$namespace" get deployment "$app" -o json | jq '{uid:.metadata.uid,generation:.metadata.generation,image:.spec.template.spec.containers[0].image}' > "$ev/post-invalid-deployment.json"
cmp "$ev/pre-invalid-deployment.json" "$ev/post-invalid-deployment.json"
echo 'Invalid Git revision reported the expected chart error; healthy deployment unchanged'
git -C "$work" revert --no-edit "$rev4"
rev5="$(git -C "$work" rev-parse HEAD)"
git -C "$work" diff --quiet "$rev1" "$rev5"
publish
wait_app "$rev5" recovered no
check_replicas 2
printf 'initial=%s\nchanged=%s\nreverted=%s\ninvalid=%s\nrecovered=%s\n' "$rev1" "$rev2" "$rev3" "$rev4" "$rev5" > "$ev/revisions.txt"
# Verify the recovered replicas are on different worker nodes and use the exact archive loaded in Phase 2.
kubectl -n "$namespace" get pods -l app.kubernetes.io/instance="$app" -o json |
  jq -e --arg image "$APP_IMAGE" '[.items[] | select(.metadata.deletionTimestamp == null) | {name:.metadata.name,node:.spec.nodeName,image:.spec.containers[0].image,ready:.status.containerStatuses[0].ready,imageID:.status.containerStatuses[0].imageID}] | select(length==2 and (map(.node)|unique|length==2) and all(.[]; .image==$image and .ready==true and (.imageID|length>0)))' > "$ev/recovered-pods.json"
while read -r pod node pod_digest; do
  docker exec "$node" crictl inspecti "$APP_IMAGE" | jq -e --arg id "$APP_IMAGE_ID" --arg digest "$pod_digest" '{id:.status.id,repoDigests:.status.repoDigests} | select(.id==$id and (.repoDigests|index($digest)!=null))' > "$ev/$pod-image.json"
  for target in 127.0.0.1 "$app.$namespace.svc.cluster.local"; do
    kubectl -n "$namespace" exec "$pod" -- python -c 'import sys,urllib.request; print(urllib.request.urlopen("http://"+sys.argv[1]+":8080/health",timeout=5).read().decode())' "$target" > "$ev/$pod-$target-health.json"
    python3 "$repo/project-2-ecs-cicd/verify-release-health.py" "$GITHUB_SHA" project4-lab < "$ev/$pod-$target-health.json"
    kubectl -n "$namespace" exec "$pod" -- python -c 'import sys,urllib.request; print(urllib.request.urlopen("http://"+sys.argv[1]+":8080/api/reservations",timeout=5).read().decode())' "$target" > "$ev/$pod-$target-reservations.json"
    python3 "$repo/project-2-ecs-cicd/verify-reservations.py" fixture < "$ev/$pod-$target-reservations.json"
    jq -e '.reservations == [{"id":1,"event":"Portfolio rehearsal"}]' "$ev/$pod-$target-reservations.json" >/dev/null
  done
done < <(jq -r '.[] | [.name,.node,.imageID] | @tsv' "$ev/recovered-pods.json")
echo 'Phase 3 acceptance passed: automated sync, scoped denies, self-heal, Git change, revert/prune, invalid revision recovery and exact fixture'
