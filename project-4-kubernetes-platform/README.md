# Project 4 — Kubernetes Platform Engineering

I had already moved the reservation application from EC2 to ECS Fargate and tested what a reliable container release looked like. ECS handled much of the underlying orchestration for me. I wanted to understand the platform beneath that abstraction: how an application gets scheduled, what controls its desired state, how network boundaries are enforced and what recovery looks like when part of the cluster fails.

I reused the reservation application from [Project 2](../project-2-ecs-cicd/README.md) in a three-node kind cluster running on one isolated Linux runner VM. A read-only SQLite fixture provides repeatable application data and keeps the lab independent of AWS.

[Back to the platform story](../README.md)

## How the cluster fits together

~~~mermaid
flowchart TB
    git["Run-local Git daemon · read only"] --> argo["Argo CD · scoped reconciler"]
    subgraph cluster["Three-node kind cluster"]
        argo -->|"Desired Helm release"| svc["Reservation Service · TCP 8080"]
        subgraph w1["Worker 1"]
            a["Reservation replica A"]
        end
        subgraph w2["Worker 2"]
            b["Reservation replica B"]
        end
        svc --> a
        svc --> b
        a --> fa[("Read-only fixture in A")]
        b --> fb[("Read-only fixture in B")]
        a <-->|"Allowed peer HTTP"| b
        a -->|"DNS TCP/UDP 53"| dns["CoreDNS"]
        b -->|"DNS TCP/UDP 53"| dns
        cilium["Cilium · policy enforcement"] --- a
        cilium --- b
        cilium --> hubble["Node-local Hubble flows"]
        a -->|"OTLP HTTP 4318"| collector["OpenTelemetry Collector"]
        b -->|"OTLP HTTP 4318"| collector
        prom["Prometheus"] -->|"Scrape 8889"| collector
        graf["Grafana"] -->|"Query 9090"| prom
        outside["Unauthorized probe"] -. "Denied" .-> a
    end
~~~

The diagram shows the application and permitted telemetry paths during normal operation. The cluster has one control-plane node and two workers.

The cluster uses kind 0.33.0, Kubernetes 1.36.4 and Cilium 1.20.6 with Kubernetes IPAM, VXLAN and kube-proxy. Tools and images are pinned for reproducibility. I kept the original Project 2 Flask/Gunicorn application and loaded the image locally. The Helm chart runs two non-root replicas on separate workers during normal operation. The fixture lives inside each pod, so I can verify the same known reservation on both without connecting the cluster to an external database.

[Cluster topology](cluster/kind.yaml) · [Cilium configuration](cluster/cilium-values.yaml) · [Application chart](charts/reservation/templates/workload.yaml)

## Knowing when a workload is actually usable

I verified the rendered Helm resources, Kubernetes admission, running image, ready service endpoints and the expected reservation response.

I separated readiness and liveness because a process can be healthy while a dependency is unavailable. I deployed a separate fault release with a nonexistent fixture path: its health endpoint still returned HTTP 200 while the reservation endpoint returned HTTP 503. The pod stayed running without restarting but was marked non-ready and non-serving in its EndpointSlice. The original release retained two ready replicas. That is a better test of application usability than counting pods.

[Helm and application validation](scripts/validate.sh) · [Readiness and endpoint assertions](scripts/check_fault_endpoints.py)

## Letting Git describe what should be running

I used Git as the source of desired state so changes, drift and recoveries could be traced to a specific revision.

I installed Argo CD Core 3.6.7 from chart 10.20.13 and configured it to reconcile the reservation chart into the `rsvp-gitops` namespace. A private Git daemon serves a real run-local commit history read-only. The AppProject restricts the source and destination; the controller's namespace Role grants only the resource operations used by the application. No UI, remote cluster or public Git listener is installed.

The test checks the exact running image and Git revision, deliberately changes the live state and verifies reconciliation. It then changes the desired configuration in an actual Git commit, exercises revision-marker pruning and rejects an invalid Helm revision. The controller must return to Synced and Healthy at the restored revision. A negative scope test rejects a destination outside the application namespace; Kubernetes authorization checks also verify the controller's permitted and denied operations.

Platform-owned network policies are installed separately from this application release, so reverting the reservation chart does not remove those boundaries.

[Argo CD application](gitops/application.yaml) · [Scope and permissions](gitops/scope.yaml) · [Git reconciliation tests](scripts/gitops.sh)

## Enforcing and verifying the network boundary

I brought the same network engineering approach to Kubernetes: deny ingress and egress by default, then permit only the identified application, DNS and telemetry paths.

| Source | Destination | Permitted traffic |
|---|---|---|
| Reservation replica | Matching reservation replica in the same lab or GitOps namespace | TCP 8080 |
| Matching reservation workload | CoreDNS in kube-system | TCP/UDP 53 |
| Instrumented GitOps reservation | OpenTelemetry Collector in the monitoring namespace | TCP 4318 |
| Prometheus | Collector metrics endpoint | TCP 8889 |
| Grafana | Prometheus | TCP 9090 |
| Grafana / Prometheus | CoreDNS | TCP/UDP 53 |

The fault-release pod has no reservation-peer exception. Tests exercise authorized connections and rejected cross-namespace ingress and egress, then correlate the source, destination, port and policy verdict in Hubble. DNS is verified through successful name resolution.

The recorded run verified **five allowed and eight denied paths with 106 correlated Hubble records**. The application and GitOps state remained healthy throughout the policy checks. Hubble records flows on each Cilium node.

[Lab network policies](network/rsvp-lab.yaml) · [GitOps network policies](network/rsvp-gitops.yaml) · [Telemetry egress](network/telemetry-egress.yaml) · [Monitoring network policies](observability/chart/templates/network.yaml) · [Connection and flow validation](scripts/network-security.sh)

## Monitoring a service without making monitoring a dependency

I instrumented the application to observe request rate, errors, latency and traces from both replicas.

I built a separate Helm chart with digest-pinned Prometheus, Grafana and OpenTelemetry Collector images. The application has an opt-in telemetry derivative with one Gunicorn worker per replica and an asynchronous bounded exporter. It instruments the reservation route, not raw request bodies, guest identifiers, headers, query strings or exception details. Server-generated lab trace IDs allow correlation without relying on guest data.

The Collector receives OTLP HTTP; Prometheus scrapes metrics and Grafana queries Prometheus. Services use ClusterIP, with runner diagnostic port-forwards bound to loopback. Grafana provides an isolated read-only viewer, and traces and alerts are captured within the lab.

I matched Grafana's queries to Prometheus results and verified traces from both replicas. In the Phase 5 exercise, 32 HTTP 503 responses triggered the reservation alert, which cleared after recovery. During the Collector outage, 16/16 reservation requests succeeded; restored telemetry confirmed recovery.

[Monitoring chart](observability/chart/Chart.yaml) · [Metrics and alert configuration](observability/chart/config/alerts.yaml) · [Telemetry implementation](observability/telemetry.py) · [Observability acceptance](scripts/observability.sh)

## What happens when a release or worker fails?

I combined workload, desired-state, network and monitoring checks in three recovery drills.

- **Pod deletion:** I remove one reservation pod and measure until a replacement joins the original survivor as a ready member, verify both replicas return the expected fixture and confirm the service responds.
- **Faulty desired state:** I introduce a broken release through an actual Git commit. Once the fault is detected, I revert the commit and check the restored revision, ready endpoints and successful reservation response. An imperative rollback would not change Argo CD's desired state and could be reconciled away.
- **Worker loss:** I pause a verified run-labelled worker while keeping DNS capacity available. For this deliberate drill, a temporary Git configuration applies ten-second not-ready/unreachable tolerations and allows the control plane to host a spare replica. I verify service recovery and rescheduling while the worker is still paused. I then unpause it and revert the temporary configuration, restoring the normal two-worker placement.

Monotonic clocks measure recovery to verified ready endpoints and successful fixture responses. The final gate verifies restored Git content, Cilium and monitoring.

[Recovery exercise implementation](scripts/resilience.py)

## Results

The [full platform exercise](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51139193517) reproduced the complete lab from a fresh runner.

| Exercise | Recorded result |
|---|---:|
| Existing repository and Project 4 tests | 228 passed |
| Authorized / unauthorized network paths | 5 allowed / 8 denied |
| Correlated Hubble flow records | 106 |
| Pod replacement | 3.34 s |
| Faulty GitOps release detected | 4.28 s |
| Git revert recovery | 8.21 s |
| Worker loss and rescheduling | 61.50 s |
| Final GitOps and monitoring recovery | Passed |

The worker-loss drill recovered service while the worker was paused. [Measured recovery, probe outcomes and archived validation](evidence/README.md)

The [subsequent replay](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51158368317) passed **234 regression and lab tests**, including automatic teardown.

## Reproduce the lab

Run [Project 4 — isolated Kubernetes lab](../.github/workflows/project4-ci.yml) from GitHub Actions. The workflow also validates relevant same-repository PRs using fresh, isolated Linux runners.

Preflight checks runner resources, cgroup v2, BPF, CIDR overlap and pinned tools, charts, image digests and dependency inventories. It builds the existing application from its locked version inventory and the telemetry derivative from hash-locked Python wheels.

The workflow validates Helm, GitOps, network policy, telemetry and recovery in sequence. It captures [allowlisted diagnostics](scripts/diagnostics.sh) and always runs [teardown](scripts/teardown.sh), verifying removal of the cluster, node containers, private Git daemon and temporary kubeconfig. Results, including partial evidence on failure, are recorded in the [checksum archive index](evidence/README.md).

Standard Kubernetes NetworkPolicy governs workload ingress and egress; DNS, kubelet probes and control-plane access have separate boundaries.

The engineering approach is familiar from networking: document the intended path, verify traffic, isolate failure and confirm the recovered service.
