# Project 4 — Kubernetes platform engineering

An isolated Kubernetes lab built around the existing Project 2 reservation application. It exercises scheduling, declarative releases, network policy, observability and incident recovery on a three-node kind cluster. The reservation data is a read-only SQLite fixture. No AWS infrastructure, credentials, production endpoints or public services are used.

## Results

The independently audited [Phase 6 run](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51139193517) replayed the complete lab from a fresh runner.

| Test | Result |
|---|---:|
| Existing Projects 1–3 and Kubernetes regression tests | 228 passed |
| Authorized / unauthorized network paths | 5 allowed / 8 denied |
| Exact Hubble flow records | 106 |
| Pod replacement | 3.34 s |
| Faulty GitOps release detected | 4.28 s |
| Git revert recovery | 8.21 s |
| Worker loss and rescheduling | 61.50 s |
| Evidence checksums | 201 verified |
| Automatic teardown | Passed |

Seven of 19 post-trigger requests timed out during the worker failure. Rescheduling and service recovery were demonstrated, not uninterrupted availability. All three nodes share a runner VM; this is not production high availability. Results apply to the exact audited commit in the [evidence index](evidence/README.md).

## Architecture

- **Cluster:** kind 0.33.0, Kubernetes 1.36.4, two workers, Cilium 1.20.6 with Kubernetes IPAM/VXLAN and kube-proxy. The published node digest determines the Kubernetes patch; it is not a production version recommendation.
- **Application:** the existing Flask/Gunicorn container, packaged with Helm. Two non-root replicas run on separate workers. Liveness and readiness are distinct; a missing database fixture fails readiness without restarting the container. Images are loaded locally, never published.
- **GitOps:** Argo CD Core 3.6.7 (chart 10.20.13) owns the reservation deployment in `rsvp-gitops`. A run-local Git daemon serves an actual commit history read-only on the private Docker network. The namespace Role and AppProject restrict reconciliation to the exact source and target. No Argo CD UI, remote cluster or public Git listener is installed.
- **Network:** namespace-wide ingress and egress default deny precede workloads. Reservation peers may communicate on TCP/8080 within their namespace and reach CoreDNS on TCP/UDP 53. Fault-release pods get no exception. Embedded node-local Hubble verifies exact allowed and denied TCP flows; no relay or UI is deployed.
- **Observability:** a separate Helm chart provides digest-pinned Prometheus, Grafana and the OpenTelemetry Collector. The instrumented derivative is opt-in, with one Gunicorn worker per replica and an asynchronous bounded exporter. Only the reservation route is monitored; request data, IDs, headers, queries and exception details are excluded except server-generated lab trace IDs used for correlation.

The monitoring namespace also uses default deny: scoped OTLP HTTP to the Collector, Prometheus-to-Collector metrics, Grafana-to-Prometheus and DNS. Services remain ClusterIP; runner port-forwards bind to loopback. Grafana is an isolated anonymous viewer with login and initial admin disabled. Prometheus has static lab scrape targets, traces use the debug exporter and alerts have no external notification destination.

## Reproduce and inspect

The [Project 4 workflow](../.github/workflows/project4-ci.yml) runs on the GitHub-hosted Linux runner. It runs for changes to the lab, application or workflow in same-repository pull requests targeting main, and for changes on the original validated development branch. For an explicit replay from main, select **Actions → Project 4 — isolated Kubernetes lab → Run workflow**. Pull-request runs validate the generated merge commit without merging the PR. Fork PRs and other refs are excluded; the workflow runs without cloud credentials or production access.

The runner checks CPU, memory, storage, cgroup v2, BPF and CIDR overlap before creating the cluster. Tools, charts and images are pinned; application and regression inventories must match their locks. A temporary Dockerfile builds the original Project 2 source unchanged. The telemetry derivative uses hash-locked Python wheels, and both Python and OS inventories are verified. Base application version locks are not a hermetic binary supply chain: PyPI wheel hashes and an immutable Debian snapshot are not pinned. The build fails if a required version or inventory changes.

The workflow executes these gates in order:

| Gate | What is checked |
|---|---|
| Foundation | 3 Ready nodes, scoped Cilium smoke (2 selected tests), Helm lint/render/server dry-run, exact release and fixture, missing-fixture readiness and EndpointSlice behavior |
| GitOps | Exact running OCI image and Git revision, drift reconciliation, actual Git commit and revert, marker pruning, negative project scope, invalid Helm revision and restored Synced/Healthy |
| Network | Authorized peers, denied cross-namespace ingress and egress, DNS and application continuity; each denial requires the exact `POLICY_DENIED` flow |
| Monitoring | Healthy targets, request rate/error rate/latency, Grafana/Prometheus query parity, trace IDs from both replicas, alert firing and clearing, real requests during Collector outage and restored telemetry |
| Resilience | Pod replacement, faulty release and Git revert, paused worker and rescheduling before unpause, restored Git content, worker placement, endpoints, traces and targets |
| Cleanup | Allowlisted diagnostics, automatic teardown and verified absence of the named cluster, node containers, Git daemon and temporary kubeconfig |

For recovery, [resilience.py](scripts/resilience.py) changes desired state in the private Git repository and reverts the commit rather than imperatively rolling back an Argo CD-managed deployment. It pauses only a verified run-labelled worker with DNS capacity remaining. The temporary lab option adds ten-second not-ready/unreachable tolerations and permits the control plane to host a spare replica. The drill then unpauses the worker and reverts that option, restoring both worker replicas. Recovery timings use monotonic clocks, exact ready endpoint identities and successful fixture responses rather than health status alone.

[Teardown](scripts/teardown.sh) runs even if a gate fails and recovers any paused run-scoped node before cleanup. Diagnostics retain only allowlisted status fields, not raw logs, secrets, kubeconfig, environment, annotations or free-text messages. The workflow uploads one checksummed evidence ZIP, including partial results on failure. [Archived evidence and verification](evidence/README.md).

## Boundaries

This lab provides workload namespace isolation, not whole-cluster or L7 authorization. Kubelet probes remain outside standard NetworkPolicy isolation; the control plane and permitted DNS traffic are not subject to the application workload boundary. No EKS, persistent tracing backend, production database, cluster-wide metrics, autoscaling or zero-downtime guarantee is demonstrated.
