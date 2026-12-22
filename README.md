# RSVP Cloud Platform

I run [RSVP Society](https://github.com/JNHolman/rsvp-society), a private-event business. Invitations, guest questions, replies and attendance used to involve a lot of coordination by text. When I started learning AWS, that gave me a real problem to build around.

My first approach was a three-tier application: a public load balancer, private application servers and a relational database. I kept adding infrastructure as I learned it. That taught me plenty, but the more I looked at what the business actually needed, the more it felt like I was building a Mack truck behind a website.

I moved RSVP Society to a lighter serverless design. Jade helps with routine guest conversations, while the application controls invitations and business rules. I kept the original AWS work as an independent engineering lab where I could test infrastructure without making the business pay to keep it running.

As a network engineer, I was interested in what happened after a service was built. Could I prove the application was reaching its database? Could I identify a bad release even if the containers were healthy? Could I recover usable data, keep automated decisions under control and verify the service after a failure?

Those questions became four connected projects spanning AWS infrastructure, delivery automation, cloud governance and Kubernetes platform engineering.

## What happened when I tested it

I tested the reservation application in AWS and in a separate Kubernetes lab. I introduced failures, measured recovery and verified the results against known application data.

| Exercise | Recorded result | What it established |
|---|---|---|
| [Private application connectivity](project-2-ecs-cicd/README.md#crossing-the-network-boundary) | EC2 and ECS returned the same **three test reservation records** | Applications in different VPCs could read the same private database |
| [Wrong-version ECS deployment](project-2-ecs-cicd/README.md#live-integrated-release-on-november-8) | Previous release verified in **3m 23s** | Detected and rejected a healthy service running the wrong revision |
| [Unhealthy ECS deployment](project-2-ecs-cicd/README.md#two-ways-to-reject-a-release) | Previous working revision restored in **13m 47s** | ECS rejected a deployment whose containers would not stabilize |
| [Encrypted database restore](project-1-cloud-foundation/README.md#recovery-evidence) | Expected test row read in **10m 02s** | The restored database held usable data |
| [Multi-AZ RDS failover](project-1-cloud-foundation/README.md#recovery-evidence) | Database failover operation completed in **19.85s** | Timed the RDS failover operation |
| [ECS scale-out](project-2-ecs-cicd/README.md#capacity-under-load) | **2 → 3 tasks** during 1,625 requests | Capacity increased in response to load |
| [AI incident investigation](project-1-cloud-foundation/README.md#ai-incident-analysis) | **77 log entries** collected; encrypted report and test notification delivered | The investigation and notification path worked |
| [AI security-priority decision](project-3-cloud-governance/README.md#live-aws-exercise) | Model suggested **P3**; policy enforced **P1** | A critical sample retained its required investigation priority |
| [Kubernetes network isolation](project-4-kubernetes-platform/evidence/README.md) | **5 allowed / 8 denied** paths; **106** correlated Hubble records | The configured network boundaries were verified against actual flows |
| [Kubernetes observability](project-4-kubernetes-platform/evidence/README.md) | **32 HTTP 503s** triggered an alert; **16/16** reservation requests succeeded during a Collector outage | Monitoring could detect a real application fault without becoming a service dependency |
| [Kubernetes recovery](project-4-kubernetes-platform/README.md#results) | Pod replacement **3.34s**; Git revert **8.21s**; worker rescheduling **61.50s** | Recovered workloads, desired state and service connectivity after disruption |

![Reconstruction of the recorded incident, release and security exercises](shared/platform-exercises.gif)

*An animated reconstruction of the recorded AWS incident, release and security exercises.*

## How the four projects fit together

**[1. Cloud Foundation](project-1-cloud-foundation/README.md)** — I started by creating a working application path in AWS. The network and identity controls keep the application and database private while allowing users to reach the service through HTTPS. I followed requests to the database, investigated an application fault and restored data from encrypted backups. That gave me a foundation I could reuse rather than build a new demo for every technology.

**[2. ECS & CI/CD](project-2-ecs-cicd/README.md)** — I moved the same reservation service into ECS Fargate on a separate VPC while keeping the database from Project 1. The focus shifted from getting the service online to controlling what reached it: the exact container version, the network path to its data and the previous working release when something went wrong.

**[3. Cloud Governance](project-3-cloud-governance/README.md)** — Once infrastructure and releases could be automated, the next question was who should have authority over them. I designed a six-account model separating management, security, log custody and workloads. I validated the account and policy design offline, then ran a focused AWS security-triage exercise to test how AI advice and fixed priority rules interact.

**[4. Kubernetes Platform Engineering](project-4-kubernetes-platform/README.md)** — ECS let me focus on the application and its release without managing a Kubernetes cluster. For the next project, I wanted to understand the responsibilities at that platform layer: where workloads run, what reconciles a deployment, which pods can communicate and what happens when a worker stops responding. I reused the reservation container in an isolated three-node kind cluster, so I could answer those questions without adding an AWS cluster or a dependency on the business.

Together, the projects follow the same application from its initial network path to controlled releases, security and recovery across two container platforms.

## How the application and its dependencies fit together

~~~mermaid
flowchart TB
    visitor["Test client"] --> edge["Foundation HTTPS entry point + WAF"]
    visitor --> edge2["Delivery HTTPS entry point + WAF"]
    subgraph aws["AWS lab · Projects 1–3"]
        edge --> ec2["Private EC2 application"]
        edge2 --> ecs["Private ECS Fargate tasks"]
        ec2 --> db[("Shared private RDS database")]
        ecs -->|"VPC peering + scoped reader access"| db
        actions["GitHub Actions · OIDC and releases"] --> ecs
        ec2 --> logs["CloudWatch logs + alarms"]
        logs --> investigation["AI incident analysis"]
        investigation --> records["Encrypted report + test notification"]
        governance["Six-account governance design · offline"] -. "Design intent" .-> ecs
        finding["Sample security alert"] --> triage["AI advice + fixed priority rule"]
    end
    subgraph k8s["Isolated Kubernetes lab · Project 4"]
        git["Run-local Git repository"] --> argo["Argo CD"]
        argo --> reservation["Helm · reservation replicas"]
        reservation --> fixture[("Pod-local SQLite fixtures")]
        cilium["Cilium + Hubble"] --- reservation
        reservation --> collector["OpenTelemetry Collector"]
        prometheus["Prometheus"] -->|"Scrape metrics"| collector
        grafana["Grafana"] -->|"Query"| prometheus
    end
    source["Project 2 reservation application source"] -.-> ecs
    source -.-> reservation
~~~

Both AWS HTTPS entry points reach the same private RDS database through separate application networks. Terraform defines the infrastructure, GitHub Actions releases the ECS application, and the offline governance blueprint defines account responsibilities.

In Kubernetes, Argo CD reconciles the Helm release from a private Git repository. Cilium enforces network policy and Hubble records the flows. Reservation pods send OTLP over TCP 4318 to the Collector; Prometheus scrapes its metrics and Grafana queries Prometheus. A read-only SQLite fixture keeps the cluster independent of AWS.

## Where automation earns its place

I use AI to summarize operational evidence, with deterministic rules and engineers retaining control of decisions.

For incident investigation, I built a Python Lambda that gathers CloudWatch logs near an alarm. In a controlled live exercise, it analyzed 77 entries from an earlier rollout and produced an encrypted report and notification. I then tightened the model request to alarm metadata and aggregate error counts, retained bounded, pattern-masked log text in the encrypted report, and added validated fallback handling. The updated boundary was verified offline. [Incident handler](project-1-cloud-foundation/terraform/ai_log_summarizer.py) · [Recorded results](project-1-cloud-foundation/README.md#ai-incident-analysis)

For security triage, AI may suggest a priority, but a fixed severity rule takes precedence. The live sample produced a P3 recommendation and a P1 enforced decision; both were recorded so an investigator could see why the model's suggestion was not followed. In a later AWS exercise, two controlled fallbacks triggered a CloudWatch alarm that reached the encrypted test subscriber. [Decision logic](project-3-cloud-governance/security-admin/ai_incident_analyzer.py) · [Live alarm receipt](project-3-cloud-governance/evidence/live-finding-lifecycle.json)

For delivery, GitHub Actions uses temporary AWS credentials through OIDC, builds versioned images and verifies the exact software served over HTTPS. The live drills exercised wrong-version detection and unstable-container rollback. I also added database-aware candidate and rollback checks, validated with simulated workflow responses. [Deployment workflow](.github/workflows/ecs-project2-deploy.yml)

For cost analysis, I built a weekly report that reads AWS Cost Explorer, ranks spending by service and generates evidence-backed recommendations. A deterministic fallback highlights the highest-cost service when the model is unavailable. Cost allocation tags support spending attribution by project. [Cost analysis implementation](project-3-cloud-governance/finops-ai/cost_analyzer.py)

## From container releases to operating Kubernetes

I started with an application packaged in Helm, then tested the difference between a process that is alive and a service that is ready to answer requests. A separate fault release pointed to a missing database fixture: the health endpoint still responded, but readiness failed and the faulty pod was excluded from ready endpoints. With Argo CD owning the release, I introduced changes through real Git commits, verified reconciliation and used a Git revert to restore the working configuration.

Networking was the part that felt most familiar. I configured default-deny ingress and egress, added explicit HTTP, DNS and telemetry paths, and correlated allowed and denied connections with node-local Hubble verdicts. The application remained usable under the new policies.

I instrumented requests with error metrics, latency and traces, generated application errors to exercise the alert, and confirmed successful reservation responses during a Collector outage. Pod deletion, Git revert and worker-loss drills then measured workload and service recovery. [Kubernetes implementation and evidence](project-4-kubernetes-platform/README.md)

## The decisions behind the architecture

The business migration taught me that a good design is not necessarily the one with the most components. I used additional infrastructure in the lab when it gave me something meaningful to test.

| Decision | Why I made it | Trade-off |
|---|---|---|
| **Keep RSVP Society serverless; retain three-tier AWS in the lab** | Meet the business's needs and preserve freedom to test failures | Separate architectures and operating expectations |
| **Public HTTPS entry points with private applications and database** | Expose only the intended request path | More routing, firewall and identity coordination |
| **One NAT gateway per Availability Zone** | Avoid dependence on one zone for private outbound traffic | Higher baseline cost |
| **Multi-AZ RDS and encrypted backups** | Exercise database redundancy and recoverable data | Higher running cost; application cutover is a separate recovery step |
| **ECS Fargate** | Concentrate on releases, networking and capacity management | Less control over container hosts |
| **OIDC, immutable Git-revision images and separate release ownership** | Scope deployment credentials to a job and identify the software actually serving | Image lifecycle and a deliberate handoff between Terraform and application delivery |
| **AI-assisted analysis with validation and fixed policy** | Make incomplete evidence useful without authorizing remediation | Explicit response validation and fallback handling |
| **Six-account governance blueprint** | Explore separation of duties without creating unnecessary accounts | Offline policy testing; separate member-account rollout |
| **kind with run-local Git and default-deny policies** | Reproduce Kubernetes operations without cloud credentials or a persistent cluster | Three nodes on one runner VM |
| **Short-lived, single-region AWS exercises** | Keep measured recovery and failure testing financially sustainable | Regional lab capacity and time-bounded exercises |

## Reproducing the work

Each project has its own README with implementation details, verification commands and links to the recorded exercises.

- [Repository CI](.github/workflows/ci.yml) validates Python, dependencies, Terraform, Lambda packages, policy tests and container security. [Infrastructure security review](shared/checkov-review.md)
- [Kubernetes workflow](.github/workflows/project4-ci.yml) provisions a fresh lab, verifies application behavior, GitOps, networking, telemetry and recovery, and removes it after recording [checksummed evidence](project-4-kubernetes-platform/evidence/README.md).
- The AWS release workflows use manual dispatch and isolated lab environments.

The point of the platform is the same discipline I use when troubleshooting a network: understand the path and dependencies, make changes traceable, investigate actual failures, and verify the result. Each project extends that approach into a different part of cloud infrastructure.

---

**Josh Holman** — Network / Cloud Infrastructure Engineer

[MIT License](LICENSE)
