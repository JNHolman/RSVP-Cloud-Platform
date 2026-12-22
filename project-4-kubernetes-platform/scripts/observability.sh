#!/usr/bin/env bash
set -Eeuo pipefail
: "${KUBECONFIG:?}" "${CLUSTER_NAME:?}" "${EVIDENCE:?}" "${GITHUB_SHA:?}" "${RUNNER_TEMP:?}" "${OBS_IMAGE:?}" "${OBS_IMAGE_ID:?}" "${APP_UID:?}" "${APP_GID:?}"
[[ "$CLUSTER_NAME" =~ ^rsvp-p4-[0-9]+-[0-9]+$ ]]
test "$(kubectl config current-context)" = "kind-$CLUSTER_NAME"
project="$(cd "$(dirname "$0")/.." && pwd)"
ns=rsvp-observability
appns=rsvp-gitops
app=reservation-gitops
ev="$EVIDENCE/observability"
scratch="$(mktemp -d "$RUNNER_TEMP/observability.XXXXXX")"
mkdir -p "$ev"
pids=()
cleanup() {
  for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done
  for pid in "${pids[@]}"; do wait "$pid" 2>/dev/null || true; done
  rm -rf -- "$scratch"
}
trap cleanup EXIT
trap 'echo "Observability acceptance failed at line $LINENO" >&2' ERR
kubectl create namespace "$ns"
kubectl label namespace "$ns" pod-security.kubernetes.io/enforce=restricted
# Namespace default deny precedes all telemetry Pods.
kubectl -n "$ns" apply -f - <<'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: bootstrap-deny
spec:
  podSelector: {}
  policyTypes: [Ingress,Egress]
  ingress: []
  egress: []
YAML
chart="$project/observability/chart"
helm lint "$chart"
helm template observability "$chart" -n "$ns" > "$scratch/rendered.yaml"
awk '/^[[:space:]]*image:/{print $2}' "$scratch/rendered.yaml" | tr -d '"' | sort > "$ev/rendered-images.txt"
diff -u <(sort "$project/locks/observability-images.lock") "$ev/rendered-images.txt"
helm install observability "$chart" -n "$ns" --wait --timeout 5m
kubectl -n "$ns" delete networkpolicy bootstrap-deny
kubectl apply -f "$project/network/telemetry-egress.yaml"
for name in collector prometheus grafana; do
  kubectl -n "$ns" rollout status "deployment/$name" --timeout=120s
done
kubectl -n "$ns" get svc -o json | jq -e '[.items[]|{name:.metadata.name,type:.spec.type,ports:[.spec.ports[].port],externalIPs:(.spec.externalIPs//[])}] | select(length==3 and all(.[];.type=="ClusterIP" and .externalIPs==[]))' > "$ev/services.json"
kubectl -n "$ns" get pods -o json | jq -e '[.items[]|{name:.metadata.name,node:.spec.nodeName,ip:.status.podIP,image:.spec.containers[0].image,imageID:.status.containerStatuses[0].imageID,ready:.status.containerStatuses[0].ready}] | select(length==3 and all(.[];.ready==true and (.imageID|length>0)))' > "$ev/monitoring-pods.json"
kubectl -n "$ns" get networkpolicy -o json | jq -S '[.items[]|{name:.metadata.name,spec:.spec}]|sort_by(.name)' > "$ev/monitoring-policies.json"
kubectl -n "$appns" get networkpolicy -o json | jq -S '[.items[]|{name:.metadata.name,spec:.spec}]|sort_by(.name)' > "$ev/application-policies.json"
# Loopback-only runner access, not ingress, NodePort or public endpoints.
kubectl -n "$ns" port-forward --address 127.0.0.1 svc/prometheus 19090:9090 > "$scratch/prometheus-forward.txt" 2>&1 & pids+=("$!")
kubectl -n "$ns" port-forward --address 127.0.0.1 svc/grafana 13000:3000 > "$scratch/grafana-forward.txt" 2>&1 & pids+=("$!")
python3 "$project/observability/check_metrics.py" targets > "$ev/targets-initial.json"
# Publish a genuine Git revision in the existing private Git remote. Argo
# alone applies the opt-in image and workload specification.
kind load image-archive "$RUNNER_TEMP/project4-observability-app.tar" --name "$CLUSTER_NAME"
work="$RUNNER_TEMP/$CLUSTER_NAME-gitops/work"
bare="$RUNNER_TEMP/$CLUSTER_NAME-gitops/repos/desired.git"
old="$(git -C "$work" rev-parse HEAD)"
test "$old" = "$(sed -n 's/^recovered=//p' "$EVIDENCE/gitops/revisions.txt")"
sed -i "s/^image: .*/image: \"$OBS_IMAGE\"/" "$work/chart/values-runtime.yaml"
printf 'telemetry:\n  enabled: true\n' >> "$work/chart/values-runtime.yaml"
git -C "$work" add chart/values-runtime.yaml
git -C "$work" commit -m 'Enable isolated reservation telemetry using verified derivative image'
revision="$(git -C "$work" rev-parse HEAD)"
git -C "$work" push "$bare" lab
git --git-dir="$bare" bundle create "$ev/desired-state.bundle" --all
git -C "$work" log --format='%H %P %s' --reverse > "$ev/git-history.txt"
kubectl -n argocd annotate application "$app" argocd.argoproj.io/refresh=hard --overwrite
app_status() {
  kubectl -n argocd get application "$app" -o json |
    jq '{revision:.status.sync.revision,sync:.status.sync.status,health:.status.health.status,automated:.status.operationState.operation.initiatedBy.automated,operation:.status.operationState.phase,operationRevision:.status.operationState.syncResult.revision,conditions:[.status.conditions[]?.type]}'
}
for _ in $(seq 1 90); do
  app_status > "$ev/gitops-instrumented.json"
  if jq -e --arg rev "$revision" '.revision==$rev and .sync=="Synced" and .health=="Healthy" and .automated==true and .operation=="Succeeded" and .operationRevision==$rev and (.conditions|index("ComparisonError")==null)' "$ev/gitops-instrumented.json" >/dev/null; then break; fi
  sleep 3
done
jq -e --arg rev "$revision" '.revision==$rev and .sync=="Synced" and .health=="Healthy" and .automated==true and .operation=="Succeeded" and .operationRevision==$rev and (.conditions|index("ComparisonError")==null)' "$ev/gitops-instrumented.json" >/dev/null
kubectl -n "$appns" get pods -l app.kubernetes.io/instance="$app" -o json |
  jq -e --arg image "$OBS_IMAGE" '[.items[]|select(.metadata.deletionTimestamp==null)|{name:.metadata.name,node:.spec.nodeName,ip:.status.podIP,image:.spec.containers[0].image,imageID:.status.containerStatuses[0].imageID,ready:.status.containerStatuses[0].ready}]|select(length==2 and (map(.node)|unique|length==2) and all(.[];.ready==true and .image==$image))' > "$ev/application-pods.json"
while read -r pod node digest; do
  docker exec "$node" crictl inspecti "$OBS_IMAGE" | jq -e --arg id "$OBS_IMAGE_ID" --arg digest "$digest" '{id:.status.id,repoDigests:.status.repoDigests}|select(.id==$id and (.repoDigests|index($digest)!=null))' > "$ev/$pod-image.json"
done < <(jq -r '.[]|[.name,.node,.imageID]|@tsv' "$ev/application-pods.json")
mapfile -t pods < <(jq -r '.[].name' "$ev/application-pods.json")
# Verify the added narrow path and denials; collect exact Hubble matches.
mapfile -t agents < <(kubectl -n kube-system get pods -l k8s-app=cilium -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
probe() {
  local label="$1" sns="$2" sp="$3" dns="$4" dp="$5" port="$6" expected="$7" direction="$8"
  local sip dip node=""
  sip="$(kubectl -n "$sns" get pod "$sp" -o jsonpath='{.status.podIP}')"
  dip="$(kubectl -n "$dns" get pod "$dp" -o jsonpath='{.status.podIP}')"
  if [[ "$direction" == EGRESS ]]; then node="$(kubectl -n "$sns" get pod "$sp" -o jsonpath='{.spec.nodeName}')"; elif [[ "$direction" == INGRESS ]]; then node="$(kubectl -n "$dns" get pod "$dp" -o jsonpath='{.spec.nodeName}')"; fi
  kubectl -n "$sns" exec -i "$sp" -- python - "$dip" "$expected" "$port" < "$project/scripts/network_probe.py" |
    jq -e --arg sn "$sns" --arg sp "$sp" --arg dn "$dns" --arg dp "$dp" --arg sip "$sip" --arg exp "$expected" --arg dir "$direction" --arg node "$node" '.+{source_namespace:$sn,source_pod:$sp,target_namespace:$dn,target_pod:$dp,source_ip:$sip,expected:$exp,direction:$dir,enforcement_node:$node}|select(.outcome==$exp)' > "$ev/$label-probe.json"
  local files=()
  for agent in "${agents[@]}"; do
    file="$scratch/$label-$agent.jsonl"
    kubectl -n kube-system exec "$agent" -c cilium-agent -- hubble observe --since 2m --from-pod "$sns/$sp" --to-pod "$dns/$dp" --protocol TCP -o json > "$file"
    files+=("$file")
  done
  python3 "$project/scripts/check_hubble.py" "$ev/$label-probe.json" "${files[@]}" > "$ev/$label-hubble.json"
}
collector="$(kubectl -n "$ns" get pods -l lab.rsvp/component=collector -o jsonpath='{.items[0].metadata.name}')"
prometheus="$(kubectl -n "$ns" get pods -l lab.rsvp/component=prometheus -o jsonpath='{.items[0].metadata.name}')"
probe otlp-authorized "$appns" "${pods[0]}" "$ns" "$collector" 4318 connected NONE
probe prometheus-denied "$appns" "${pods[0]}" "$ns" "$prometheus" 9090 timeout EGRESS
probe otlp-unauthorized rsvp-policy-probes outside-gitops "$ns" "$collector" 4318 timeout INGRESS
echo 'Telemetry-only permitted path and unauthorized paths verified with Hubble'
traffic() {
  local mode="$1" pid1 pid2
  kubectl -n "$appns" exec -i "${pods[0]}" -- python - "$mode" < "$project/observability/traffic.py" > "$ev/$mode-a.json" & pid1=$!
  kubectl -n "$appns" exec -i "${pods[1]}" -- python - "$mode" < "$project/observability/traffic.py" > "$ev/$mode-b.json" & pid2=$!
  wait "$pid1"; wait "$pid2"
}
trace_check() {
  local mode="$1" suffix="$2" matched=0
  for _ in $(seq 1 12); do
    if kubectl -n "$ns" logs deploy/collector --since=2m |
      python3 "$project/observability/check_trace.py" "$ev/$mode-$suffix.json" > "$ev/$mode-$suffix-trace.json"; then matched=1; break; fi
    sleep 2
  done
  test "$matched" -eq 1
}
traffic normal
python3 "$project/observability/check_metrics.py" baseline > "$ev/metrics-baseline.json"
trace_check normal a
trace_check normal b
echo 'Positive request rate and latency, exact dashboard query parity and both replica traces verified'
# Actual missing-fixture 503s from a temporary loopback-only process.
# Keep good traffic flowing on the other replica while observing the alert.
kubectl -n "$appns" exec -i "${pods[0]}" -- python - fault < "$project/observability/traffic.py" > "$ev/fault-a.json" & fault=$!
pids+=("$fault")
kubectl -n "$appns" exec -i "${pods[1]}" -- python - normal < "$project/observability/traffic.py" > "$ev/fault-healthy-b.json" & healthy=$!
pids+=("$healthy")
python3 "$project/observability/check_metrics.py" firing > "$ev/metrics-firing.json"
wait "$fault"; wait "$healthy"
python3 "$project/observability/check_metrics.py" cleared > "$ev/alert-cleared.json"
echo 'Actual reservation 503s raised intended alert and it cleared after fault stopped'
# Collector outage: wait for the removed endpoint, then demonstrate successful
# real reservation responses from BOTH application replicas, not merely /health.
kubectl -n "$ns" scale deployment collector --replicas=0
kubectl -n "$ns" wait --for=delete pod/"$collector" --timeout=120s
kubectl -n "$ns" get endpointslices -l kubernetes.io/service-name=collector -o json |
  jq -e '[.items[].endpoints[]? | select(.conditions.ready==true)]|select(length==0)' > "$ev/collector-outage-endpoints.json"
traffic outage
kubectl -n "$ns" scale deployment collector --replicas=1
kubectl -n "$ns" rollout status deployment/collector --timeout=120s
python3 "$project/observability/check_metrics.py" targets > "$ev/targets-recovered.json"
traffic recovered
trace_check recovered a
trace_check recovered b
app_status > "$ev/gitops-final.json"
jq -e --arg rev "$revision" '.revision==$rev and .sync=="Synced" and .health=="Healthy" and (.conditions|index("ComparisonError")==null)' "$ev/gitops-final.json" >/dev/null
for pod in "${pods[@]}"; do
  kubectl -n "$appns" exec "$pod" -- python -c 'import json,urllib.request; r=json.load(urllib.request.urlopen("http://reservation-gitops.rsvp-gitops.svc.cluster.local:8080/api/reservations",timeout=4)); assert r=={"reservations":[{"id":1,"event":"Portfolio rehearsal"}]}; print(json.dumps(r))' > "$ev/$pod-final-service.json"
done
echo 'Phase 5 observability acceptance passed: targets, SLIs, dashboard parity, traces, alert firing/clearing, collector outage/recovery, policy and GitOps health'
