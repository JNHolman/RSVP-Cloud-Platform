#!/usr/bin/env bash
# Capture only allowlisted lab status fields. Never collect raw logs, Secret objects,
# kubeconfig contents, pod environment, annotations or free-text event/status messages.
set -euo pipefail
: "${EVIDENCE:?}" "${CLUSTER_NAME:?}" "${KUBECONFIG:?}"
out="$EVIDENCE/diagnostics"
mkdir -p "$out"
status="$out/status.txt"
printf 'prior_job_status=%s\n' "${PRIOR_JOB_STATUS:-unknown}" > "$status"
if [[ ! "$CLUSTER_NAME" =~ ^rsvp-p4-[0-9]+-[0-9]+$ ]] ||
   [[ ! -f "$KUBECONFIG" ]] ||
   [[ "$(kubectl --request-timeout=5s config current-context 2>/dev/null || true)" != "kind-$CLUSTER_NAME" ]]; then
  echo 'Lab context unavailable; no cluster query attempted' | tee -a "$status"
  if [[ "${PRIOR_JOB_STATUS:-unknown}" == success ]]; then exit 1; fi
  exit 0
fi
failures=0
collect() {
  local file="$1" filter="$2"
  shift 2
  if timeout 20s kubectl --request-timeout=10s "$@" -o json 2>/dev/null |
     jq "$filter" > "$out/$file.tmp" 2>/dev/null; then
    mv "$out/$file.tmp" "$out/$file"
    echo "$file: captured" >> "$status"
  else
    rm -f "$out/$file.tmp"
    echo "$file: unavailable" >> "$status"
    failures=$((failures+1))
  fi
}
# API-controlled reasons can be arbitrary strings: retain only short reason tokens.
reason='def token: if type == "string" and test("^[A-Za-z0-9_:-]{1,80}$") then . else null end;'
collect nodes.json "$reason"'[.items[] | {name:.metadata.name,conditions:[.status.conditions[]? | {type,status,reason:(.reason|token)}]}]' get nodes
for ns in rsvp-lab kube-system cilium-test-1 argocd rsvp-gitops rsvp-policy-probes rsvp-observability; do
  collect "$ns-pods.json" "$reason"'[.items[] | {name:.metadata.name,namespace:.metadata.namespace,node:.spec.nodeName,phase:.status.phase,podIP:.status.podIP,
    conditions:[.status.conditions[]? | {type,status,reason:(.reason|token)}],
    containers:[.status.containerStatuses[]? | {name,ready,started,restartCount,imageID,state:((.state // {})|keys),waitingReason:(.state.waiting.reason|token),terminationReason:(.state.terminated.reason|token),exitCode:.state.terminated.exitCode}]}]' -n "$ns" get pods
  collect "$ns-events.json" "$reason"'[.items[] | {type,reason:(.reason|token),count,object:{kind:.involvedObject.kind,name:.involvedObject.name}}]' -n "$ns" get events
done
collect rsvp-deployments.json '[.items[] | {name:.metadata.name,desired:.spec.replicas,replicas:.status.replicas,ready:.status.readyReplicas,available:.status.availableReplicas}]' -n rsvp-lab get deployments
collect rsvp-endpointslices.json '[.items[] | {name:.metadata.name,service:.metadata.labels["kubernetes.io/service-name"],addressType,endpoints:[.endpoints[]? | {addresses,conditions:{ready:.conditions.ready,serving:.conditions.serving,terminating:.conditions.terminating},target:{kind:.targetRef.kind,name:.targetRef.name,uid:.targetRef.uid}}]}]' -n rsvp-lab get endpointslices
collect cilium-daemonsets.json '[.items[] | {name:.metadata.name,desired:.status.desiredNumberScheduled,ready:.status.numberReady,available:.status.numberAvailable}]' -n kube-system get daemonsets
collect gitops-applications.json '[.items[] | {name:.metadata.name,project:.spec.project,destination:.spec.destination,syncStatus:.status.sync.status,revision:.status.sync.revision,health:.status.health.status,operationPhase:.status.operationState.phase,conditions:[.status.conditions[]?|{type,lastTransitionTime}]}]' -n argocd get applications.argoproj.io
collect gitops-deployments.json '[.items[] | {name:.metadata.name,desired:.spec.replicas,ready:.status.readyReplicas,available:.status.availableReplicas}]' -n rsvp-gitops get deployments
if docker inspect "$CLUSTER_NAME-git" --format '{{json .State}}' 2>/dev/null |
   jq '{status:.Status,running:.Running,exitCode:.ExitCode}' > "$out/git-daemon.json.tmp" 2>/dev/null; then
  mv "$out/git-daemon.json.tmp" "$out/git-daemon.json"
  echo 'git-daemon.json: captured' >> "$status"
else
  rm -f "$out/git-daemon.json.tmp"
  echo 'git-daemon.json: unavailable' >> "$status"
  failures=$((failures+1))
fi
echo "Sanitized pre-teardown diagnostics: $failures unavailable queries" | tee -a "$status"
# Preserve partial evidence on an earlier failure. On a successful lab run,
# missing diagnostics are themselves a failed gate. Teardown always follows.
if [[ "${PRIOR_JOB_STATUS:-unknown}" == success && "$failures" -ne 0 ]]; then exit 1; fi
