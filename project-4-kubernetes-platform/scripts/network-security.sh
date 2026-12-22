#!/usr/bin/env bash
# Verify application policy using live TCP probes and node-local Hubble records.
set -Eeuo pipefail
trap 'echo "Network-security acceptance failure at line $LINENO" >&2' ERR
: "${KUBECONFIG:?}" "${CLUSTER_NAME:?}" "${EVIDENCE:?}" "${APP_IMAGE:?}" "${APP_UID:?}" "${APP_GID:?}" "${APP_IMAGE_ID:?}" "${RUNNER_TEMP:?}"
[[ "$CLUSTER_NAME" =~ ^rsvp-p4-[0-9]+-[0-9]+$ ]]
test "$(kubectl config current-context)" = "kind-$CLUSTER_NAME"
project="$(cd "$(dirname "$0")/.." && pwd)"
ev="$EVIDENCE/network-security"
scratch="$(mktemp -d "$RUNNER_TEMP/project4-hubble.XXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
mkdir -p "$ev"
kubectl create namespace rsvp-policy-probes
kubectl label namespace rsvp-policy-probes pod-security.kubernetes.io/enforce=restricted
# This control namespace intentionally permits outbound traffic so target ingress
# denial can be attributed separately from source egress denial.
mapfile -t agents < <(kubectl -n kube-system get pods -l k8s-app=cilium -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
test "${#agents[@]}" -eq 3
for agent in "${agents[@]}"; do
  kubectl -n kube-system exec "$agent" -c cilium-agent -- hubble status > "$ev/$agent-status.txt"
  grep -F 'Healthcheck' "$ev/$agent-status.txt" | grep -F 'Ok'
done

# Cross-namespace controls use the exact same image, labels and destination port.
# The only intended difference from an allowed peer is namespace membership.
create_probe() {
  local name="$1" app="$2"
  jq -n --arg name "$name" --arg app "$app" --arg image "$APP_IMAGE" \
    --argjson uid "$APP_UID" --argjson gid "$APP_GID" '{
      apiVersion:"v1",kind:"Pod",
      metadata:{name:$name,namespace:"rsvp-policy-probes",labels:{
        "app.kubernetes.io/name":"reservation","app.kubernetes.io/instance":$app}},
      spec:{automountServiceAccountToken:false,restartPolicy:"Never",
        securityContext:{runAsNonRoot:true,runAsUser:$uid,runAsGroup:$gid,seccompProfile:{type:"RuntimeDefault"}},
        containers:[{name:"probe",image:$image,imagePullPolicy:"Never",
          command:["python","-m","http.server","8080","--bind","0.0.0.0","--directory","/tmp"],
          readinessProbe:{tcpSocket:{port:8080},periodSeconds:2},
          securityContext:{allowPrivilegeEscalation:false,readOnlyRootFilesystem:true,capabilities:{drop:["ALL"]}},
          resources:{requests:{cpu:"25m",memory:"32Mi"},limits:{cpu:"100m",memory:"128Mi"}}}]}}' |
    kubectl create -f -
  kubectl -n rsvp-policy-probes wait --for=condition=Ready "pod/$name" --timeout=120s
  local node digest
  node="$(kubectl -n rsvp-policy-probes get pod "$name" -o jsonpath='{.spec.nodeName}')"
  digest="$(kubectl -n rsvp-policy-probes get pod "$name" -o jsonpath='{.status.containerStatuses[0].imageID}')"
  docker exec "$node" crictl inspecti "$APP_IMAGE" |
    jq -e --arg id "$APP_IMAGE_ID" --arg digest "$digest" '{id:.status.id,repoDigests:.status.repoDigests} | select(.id==$id and (.repoDigests|index($digest)!=null))' > "$ev/$name-image.json"
  kubectl -n rsvp-policy-probes exec "$name" -- python -c 'import urllib.request; r=urllib.request.urlopen("http://127.0.0.1:8080/",timeout=4); assert r.status == 200; print("control HTTP server ready")' | tee "$ev/$name-control.txt"
}
create_probe outside-lab reservation
create_probe outside-gitops reservation-gitops

# Query bounded node-local Hubble records after each probe, never exporting raw
# flows or payloads. The checker correlates exact pod names, IPs and TCP ports.
check_path() {
  local label="$1" sns="$2" sp="$3" dns="$4" dp="$5" expected="$6" direction="$7"
  local sip dip snode dnode enforce=""
  sip="$(kubectl -n "$sns" get pod "$sp" -o jsonpath='{.status.podIP}')"
  dip="$(kubectl -n "$dns" get pod "$dp" -o jsonpath='{.status.podIP}')"
  snode="$(kubectl -n "$sns" get pod "$sp" -o jsonpath='{.spec.nodeName}')"
  dnode="$(kubectl -n "$dns" get pod "$dp" -o jsonpath='{.spec.nodeName}')"
  if [[ "$direction" == INGRESS ]]; then enforce="$dnode"; elif [[ "$direction" == EGRESS ]]; then enforce="$snode"; fi
  kubectl -n "$sns" exec -i "$sp" -- python - "$dip" "$expected" < "$project/scripts/network_probe.py" |
    jq -e --arg sn "$sns" --arg sp "$sp" --arg dn "$dns" --arg dp "$dp" \
      --arg sip "$sip" --arg expected "$expected" --arg dir "$direction" --arg node "$enforce" \
      '. + {source_namespace:$sn,source_pod:$sp,source_ip:$sip,target_namespace:$dn,target_pod:$dp,
        expected:$expected,direction:$dir,enforcement_node:$node} | select(.outcome==$expected)' > "$ev/$label-probe.json"
  local raw=() agent matched=0
  for attempt in $(seq 1 6); do
    raw=()
    for agent in "${agents[@]}"; do
      file="$scratch/$label-$agent.jsonl"
      kubectl -n kube-system exec "$agent" -c cilium-agent -- hubble observe \
        --since 2m --from-pod "$sns/$sp" --to-pod "$dns/$dp" --protocol TCP -o json > "$file"
      raw+=("$file")
    done
    if python3 "$project/scripts/check_hubble.py" "$ev/$label-probe.json" "${raw[@]}" > "$ev/$label-hubble.json"; then
      matched=1; break
    fi
    sleep 2
  done
  test "$matched" -eq 1
  printf '%s: %s + exact Hubble verdict verified\n' "$label" "$expected"
}
for ns in rsvp-lab rsvp-gitops; do
  app=reservation
  outside=outside-lab
  if [[ "$ns" == rsvp-gitops ]]; then app=reservation-gitops; outside=outside-gitops; fi
  # Compare full semantic specs, not API-managed metadata (generation changes
  # during a dry-run apply even when isolation rules are identical).
  canonical='[.[] | (if .kind=="List" then .items[] else . end) |
    {name:.metadata.name,namespace:.metadata.namespace,
     spec:(.spec | .ingress=(.ingress // []) | .egress=(.egress // []))}] |
    sort_by(.name) | select(map(.name)==["default-deny","reservation-dns","reservation-peer-http"])'
  kubectl create --dry-run=client -f "$project/network/$ns.yaml" -o json |
    jq -e -S -s "$canonical" > "$ev/$ns-expected-policies.json"
  kubectl -n "$ns" get networkpolicies -o json |
    jq -e -S -s "$canonical" > "$ev/$ns-policies.json"
  diff -u "$ev/$ns-expected-policies.json" "$ev/$ns-policies.json"
  kubectl -n "$ns" get ciliumnetworkpolicies -o json | jq -e '.items|length==0' >/dev/null
  mapfile -t pods < <(kubectl -n "$ns" get pods -l "app.kubernetes.io/instance=$app" -o json |
    jq -r '.items[] | select(.metadata.deletionTimestamp==null and .status.containerStatuses[0].ready==true) | .metadata.name')
  test "${#pods[@]}" -eq 2
  check_path "$ns-peer-a-b" "$ns" "${pods[0]}" "$ns" "${pods[1]}" connected NONE
  check_path "$ns-peer-b-a" "$ns" "${pods[1]}" "$ns" "${pods[0]}" connected NONE
  check_path "$ns-unauthorized-ingress" rsvp-policy-probes "$outside" "$ns" "${pods[0]}" timeout INGRESS
  check_path "$ns-unauthorized-egress" "$ns" "${pods[0]}" rsvp-policy-probes "$outside" timeout EGRESS
  if [[ "$ns" == rsvp-lab ]]; then
    fault="$(kubectl -n "$ns" get pod -l app.kubernetes.io/instance=reservation-fault -o jsonpath='{.items[0].metadata.name}')"
    test -n "$fault"
    check_path "$ns-wrong-release-egress" "$ns" "${pods[0]}" "$ns" "$fault" timeout EGRESS
    check_path "$ns-fault-default-deny" "$ns" "$fault" "$ns" "${pods[0]}" timeout EGRESS
  fi
  # Confirm the Service, DNS and application fixture remain functional after negatives.
  for pod in "${pods[@]}"; do
    kubectl -n "$ns" exec "$pod" -- python -c 'import json,sys,urllib.request; r=json.load(urllib.request.urlopen("http://"+sys.argv[1]+":8080/api/reservations",timeout=5)); assert r["reservations"]==[{"id":1,"event":"Portfolio rehearsal"}]; print(json.dumps(r))' "$app.$ns.svc.cluster.local" > "$ev/$ns-$pod-fixture.json"
  done
done
kubectl get ciliumclusterwidenetworkpolicies -o json | jq -e '.items|length==0' >/dev/null
kubectl -n argocd get application reservation-gitops -o json |
  jq -e '{sync:.status.sync.status,revision:.status.sync.revision,health:.status.health.status,conditions:[.status.conditions[]?.type]} | select(.sync=="Synced" and .health=="Healthy" and (.conditions|index("ComparisonError")==null))' > "$ev/gitops-final.json"
test "$(jq -r .revision "$ev/gitops-final.json")" = "$(sed -n 's/^recovered=//p' "$EVIDENCE/gitops/revisions.txt")"
echo 'Phase 4 network acceptance passed: namespace default-deny, exact peer HTTP and DNS permissions, ingress/egress policy drops, fixture and GitOps health'
