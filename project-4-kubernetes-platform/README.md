# Project 4 — Kubernetes Platform Engineering

I had already moved the reservation application from EC2 to ECS Fargate and tested what a reliable container release looked like. ECS handled much of the underlying orchestration for me. I wanted to understand the platform beneath that abstraction: how an application gets scheduled, what controls its desired state, how network boundaries are enforced and what recovery looks like when part of the cluster fails.

I reused the reservation application from [Project 2](../project-2-ecs-cicd/README.md) rather than build a separate application for Kubernetes. I chose a three-node kind cluster so I could test the same engineering questions on a fresh, isolated runner without an AWS cluster, production credentials, guest data or persistent infrastructure. The application reads a fixed, read-only SQLite test fixture instead of the AWS database.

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

This diagram shows the application and permitted telemetry paths during normal operation. The control plane is a third kind node; all nodes share one runner VM. Temporary recovery placement is described below.

The cluster uses kind 0.33.0, Kubernetes 1.36.4 and Cilium 1.20.6 with Kubernetes IPAM, VXLAN and kube-proxy. These versions come from the pinned dependencies for this exercise. I kept the original Project 2 Flask/Gunicorn application and loaded the image locally. The Helm chart runs two non-root replicas on separate workers during normal operation. The fixture lives inside each pod, so I can verify the same known reservation on both without connecting the cluster to an external database.

[Cluster topology](cluster/kind.yaml) · [Cilium configuration](cluster/cilium-values.yaml) · [Application chart](charts/reservation/templates/workload.yaml)

## Knowing when a workload is actually usable

My first goal was not simply to see two running pods. I wanted to verify the image, the service and the data returned by the application. The Helm validation checks the rendered resources, server-side admission, actual release, ready endpoints and known reservation response.

I separated readiness and liveness because a process can be healthy while a dependency is unavailable. I deployed a separate fault release with a nonexistent fixture path: its health endpoint still returned HTTP 200 while the reservation endpoint returned HTTP 503. The pod stayed running without restarting but was marked non-ready and non-serving in its EndpointSlice. The original release retained two ready replicas. That is a better test of application usability than counting pods.

[Helm and application validation](scripts/validate.sh) · [Readiness and endpoint assertions](scripts/check_fault_endpoints.py)

## Letting Git describe what should be running

A deployment is easy to change from the command line. The harder question is how to keep the running configuration aligned with an approved version, and how to make unauthorized or broken changes visible.

I installed Argo CD Core 3.6.7 from chart 10.20.13 and configured it to reconcile the reservation chart into the `rsvp-gitops` namespace. A private Git daemon serves a real run-local commit history read-only. The AppProject restricts the source and destination; the controller's namespace Role grants only the resource operations used by the application. No UI, remote cluster or public Git listener is installed.

The test checks the exact running image and Git revision, deliberately changes the live state and verifies reconciliation. It then changes the desired configuration in an actual Git commit, exercises revision-marker pruning and rejects an invalid Helm revision. The controller must return to Synced and Healthy at the restored revision. A negative scope test rejects a destination outside the application namespace; Kubernetes authorization checks also verify the controller's permitted and denied operations.

Platform-owned network policies are installed separately from this application release, so reverting the reservation chart does not remove those boundaries.

[Argo CD application](gitops/application.yaml) · [Scope and permissions](gitops/scope.yaml) · [Git reconciliation tests](scripts/gitops.sh)

## Proving the network boundary instead of assuming it exists

This was the part of Kubernetes I connected most directly to my network engineering background. Separating workloads into namespaces is useful for organization, but the names alone do not restrict traffic. I configured namespace-wide ingress and egress default deny before deploying the reservation workload, then added narrowly selected exceptions.

| Source | Destination | Permitted traffic |
|---|---|---|
| Reservation replica | Matching reservation replica in the same lab or GitOps namespace | TCP 8080 |
| Matching reservation workload | CoreDNS in kube-system | TCP/UDP 53 |
| Instrumented GitOps reservation | OpenTelemetry Collector in the monitoring namespace | TCP 4318 |
| Prometheus | Collector metrics endpoint | TCP 8889 |
| Grafana | Prometheus | TCP 9090 |
| Grafana / Prometheus | CoreDNS | TCP/UDP 53 |

A wrong-release pod has no reservation-peer exception. The tests attempt actual connections from authorized replicas and unauthorized pods, including cross-namespace ingress and egress. I require a matching Hubble flow with the expected source, destination, port and policy verdict rather than treating a timeout alone as proof. DNS is verified functionally. The monitoring namespace also has default-deny policies.

The independently verified full run recorded **five allowed and eight denied paths with 106 correlated Hubble records**. The same application and GitOps state remained usable after the policy checks. Hubble runs node-locally with Cilium; no relay or UI is required for this evidence.

[Lab network policies](network/rsvp-lab.yaml) · [GitOps network policies](network/rsvp-gitops.yaml) · [Telemetry egress](network/telemetry-egress.yaml) · [Monitoring network policies](observability/chart/templates/network.yaml) · [Connection and flow validation](scripts/network-security.sh)

## Monitoring a service without making monitoring a dependency

I wanted more than infrastructure health checks. I wanted to see what a client would experience: how many requests succeeded, returned errors or slowed down, and whether those requests could be traced to the application.

I built a separate Helm chart with digest-pinned Prometheus, Grafana and OpenTelemetry Collector images. The application has an opt-in telemetry derivative with one Gunicorn worker per replica and an asynchronous bounded exporter. It instruments the reservation route, not raw request bodies, guest identifiers, headers, query strings or exception details. Server-generated lab trace IDs allow correlation without relying on guest data.

The Collector receives OTLP HTTP; Prometheus scrapes the Collector's metrics, and Grafana queries Prometheus. All services are ClusterIP and the runner's diagnostic port-forwards bind to loopback. Grafana is an isolated anonymous viewer with login and its initial admin disabled. The lab uses static metrics targets, a debug trace exporter and a local alert with no external notification destination.

I compare the dashboard queries with the underlying Prometheus results, check request rate/error rate/latency and require actual trace IDs from both replicas. I introduce a real reservation failure and wait for the intended alert to fire, then remove the fault and verify it clears. The recorded Phase 5 exercise generated **32 HTTP 503 responses**. I also removed the Collector while serving requests: **16 out of 16** reservation responses succeeded during that outage. After restoring it, I verified new telemetry was arriving.

[Monitoring chart](observability/chart/Chart.yaml) · [Metrics and alert configuration](observability/chart/config/alerts.yaml) · [Telemetry implementation](observability/telemetry.py) · [Observability acceptance](scripts/observability.sh)

## What happens when a release or worker fails?

Once the application, reconciliation, network security and telemetry checks were working, I tested how they behave during recovery instead of treating them as separate demonstrations.

- **Pod deletion:** I remove one reservation pod and measure until a replacement joins the original survivor as a ready member, verify both replicas return the expected fixture and confirm the service responds.
- **Faulty desired state:** I introduce a broken release through an actual Git commit. Once the fault is detected, I revert the commit and check the restored revision, ready endpoints and successful reservation response. An imperative rollback would not change Argo CD's desired state and could be reconciled away.
- **Worker loss:** I pause a verified run-labelled worker while keeping DNS capacity available. For this deliberate drill, a temporary Git configuration applies ten-second not-ready/unreachable tolerations and allows the control plane to host a spare replica. I verify service recovery and rescheduling while the worker is still paused. I then unpause it and revert the temporary configuration, restoring the normal two-worker placement.

I measure recovery with monotonic clocks and require exact ready endpoint identities, successful reads of the fixture and restored Git content. The final gate also verifies Cilium and monitoring are healthy again. This matters because replacing a pod does not establish that traffic or the original service has recovered.

[Recovery exercise implementation](scripts/resilience.py)

## Results

The independently audited [Phase 6 replay](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51139193517) started from a fresh runner and re-exercised the previous phases together.

| Exercise | Recorded result |
|---|---:|
| Existing repository and Project 4 tests | 228 passed |
| Authorized / unauthorized network paths | 5 allowed / 8 denied |
| Correlated Hubble flow records | 106 |
| Pod replacement | 3.34 s |
| Faulty GitOps release detected | 4.28 s |
| Git revert recovery | 8.21 s |
| Worker loss and rescheduling | 61.50 s |
| Evidence checksums | 201 verified |
| Final GitOps, monitoring and automatic teardown | Passed |

Seven of the 19 post-trigger requests timed out during the worker-loss exercise. The measured result was rescheduling and recovered service, not uninterrupted availability. The control plane and workers run on one VM, so this exercise tests Kubernetes behavior rather than independent-host high availability.

Subsequent [code-cleanup replay](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51158368317) passed **234 regression and lab tests** and repeated the full set of live gates, including verified teardown and 201 evidence checksums. Each result belongs to its recorded revision. See the [independently verified archives and checksums](evidence/README.md).

## Reproduce the lab

The [Project 4 GitHub Actions workflow](../.github/workflows/project4-ci.yml) runs on a fresh GitHub-hosted Linux runner. For an explicit replay from main, select **Actions → Project 4 — isolated Kubernetes lab → Run workflow**. It also runs for relevant same-repository pull requests targeting main and on the original validated development branch; a PR run tests the generated merge commit without merging it. Fork PRs and unrelated refs are excluded.

The preflight verifies CPU, memory, storage, cgroup v2, BPF and CIDR overlap before creating anything. It checks pinned tools, chart and image digests, and application and regression dependency inventories. A temporary Dockerfile builds the existing application source unchanged; the telemetry derivative uses hash-locked Python wheels. The base application's locks verify versions and OS package inventory rather than claiming a hermetic binary supply chain (PyPI wheel hashes and an immutable Debian snapshot are not pinned).

The workflow validates the Helm application, real GitOps revisions, network flow evidence, telemetry and recovery in order. Even when a gate fails, the workflow captures [allowlisted diagnostics](scripts/diagnostics.sh) and runs [teardown](scripts/teardown.sh) to remove the named cluster, labelled node containers, private Git daemon and temporary kubeconfig. The teardown script verifies those resources are absent and attempts to unpause any frozen run-labelled worker before disposal. Diagnostics omit raw logs, secrets, credentials, kubeconfig, environment values, annotations and free-text messages. Each run produces a checksummed artifact with partial evidence retained on failure.

The network boundaries are workload-level ingress and egress policies, not whole-cluster or application-layer authorization. Kubelet probes, the cluster control plane and permitted DNS have different boundaries. I chose this isolated approach to test the mechanics of platform engineering, not to represent a production EKS service with independent hosts, persistent tracing, production data, cluster-wide metrics or autoscaling.

What I take from this exercise is familiar from enterprise networking: document the intended path, verify the real traffic, isolate a failure and check the service again once it recovers. Kubernetes gave me a different place to practice that same approach.
