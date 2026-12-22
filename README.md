# RSVP Cloud Platform

I run [RSVP Society](https://github.com/JNHolman/rsvp-society), a private-event business. Invitations, guest questions, replies and attendance used to involve a lot of coordination by text. When I started learning AWS, that gave me a real problem to build around.

My first approach was a three-tier application: a public load balancer, private application servers and a relational database. I kept adding infrastructure as I learned it. That taught me plenty, but the more I looked at what the business actually needed, the more it felt like I was building a Mack truck behind a website.

I moved RSVP Society to a lighter serverless design. Jade helps with routine guest conversations, while the application controls invitations and business rules. I kept the original AWS work as an independent engineering lab where I could test infrastructure without making the business pay to keep it running.

As a network engineer, I was interested in what happened after a service was built. Could I prove the application was reaching its database? Could I identify a bad release even if the containers were healthy? Could I recover usable data, keep automated decisions under control and verify the service after a failure?

Those questions became four connected projects spanning AWS infrastructure, delivery automation, cloud governance and Kubernetes platform engineering.

## What happened when I tested it

I tested the reservation application using controlled AWS exercises and, later, a separate Kubernetes environment. I introduced failures, measured recovery and checked the result against known data instead of relying on a console status or a successful deployment command.

| Exercise | Recorded result | What it established |
|---|---|---|
| [Private application connectivity](project-2-ecs-cicd/README.md#crossing-the-network-boundary) | EC2 and ECS returned the same **three test reservation records** | Applications in different VPCs could read the same private database |
| [Wrong-version ECS deployment](project-2-ecs-cicd/README.md#live-integrated-release-on-november-8) | Previous release verified in **3m 23s** | A responding service can still serve the wrong software; the release check caught it |
| [Unhealthy ECS deployment](project-2-ecs-cicd/README.md#two-ways-to-reject-a-release) | Previous working revision restored in **13m 47s** | ECS rejected a deployment whose containers would not stabilize |
| [Encrypted database restore](project-1-cloud-foundation/README.md#recovery-evidence) | Expected test row read in **10m 02s** | The restored database held usable data |
| [Multi-AZ RDS failover](project-1-cloud-foundation/README.md#recovery-evidence) | Database operation completed in **19.85s** | The database operation was timed, separately from application recovery |
| [ECS scale-out](project-2-ecs-cicd/README.md#capacity-under-load) | **2 → 3 tasks** during 1,625 requests | Capacity increased in response to load |
| [AI incident investigation](project-1-cloud-foundation/README.md#ai-incident-analysis) | **77 log entries** collected; encrypted report and test notification delivered | The investigation and notification path worked |
| [AI security-priority decision](project-3-cloud-governance/README.md#live-aws-exercise) | Model suggested **P3**; policy enforced **P1** | A critical alert retained its required priority despite the model's advice |
| [Kubernetes network isolation](project-4-kubernetes-platform/evidence/README.md) | **5 allowed / 8 denied** paths; **106** correlated Hubble records | The configured network boundaries were verified against actual flows |
| [Kubernetes observability](project-4-kubernetes-platform/evidence/README.md) | **32 HTTP 503s** triggered an alert; **16/16** reservation requests succeeded during a Collector outage | Monitoring could detect a real application fault without becoming a service dependency |
| [Kubernetes recovery](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51139193517) | Pod replacement **3.34s**; Git revert **8.21s**; worker rescheduling **61.50s** | Recovered workloads, desired state and service connectivity |
| [Kubernetes regression and cleanup](project-4-kubernetes-platform/README.md#results) | **228 tests**, **201 evidence checksums** and verified teardown | The independently audited Phase 6 run reproduced the full lab on a fresh runner |

These are results from specific exercises, not interchangeable recovery guarantees. The AWS database restore verified data rather than application cutover, and the scale-out was observed without a complete scale-in cycle. The Kubernetes worker-loss drill included seven request timeouts out of 19 probes. Each measurement is tied to the underlying evidence.

![Reconstruction of the recorded incident, release and security exercises](shared/platform-exercises.gif)

*25-second reconstruction from recorded AWS exercise results, not a live recording. The links above lead to the underlying evidence.*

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

The two AWS HTTPS entry points lead to the same private RDS database through different application networks. Terraform defines the infrastructure. GitHub Actions delivers the versioned ECS application. The governance design describes how responsibility could be split across accounts; it was not deployed over those applications.

In Kubernetes, Argo CD reconciles the Helm release from a private, run-local Git history. Cilium enforces workload network policy and Hubble lets me inspect the resulting flows. The monitoring stack receives application telemetry through a narrow, permitted path. This lab uses its own fixture rather than connecting to AWS.

## Where automation earns its place

The AI work here is about using evidence to assist an engineer, not handing a model the keys to the infrastructure.

For incident investigation, a Python Lambda gathers CloudWatch logs around the alarm and keeps a bounded sample of up to 120 entries. In the earlier live exercise, I manually placed the development load balancer's 5xx alarm into ALARM state to test the investigation path. The report used 77 entries from the alarm's log window, including real 503 errors from the earlier rollout; the model's suggested explanation did not establish the original Gunicorn startup cause. After that exercise, I narrowed the external model request to aggregate HTTP-status and connection-refusal counts, alarm category/state and collection status. Bounded log text remains in the encrypted report with pattern-based masking. The narrower request, expanded redaction and category-only fallback errors were verified offline; log masking is best-effort, not general data-loss prevention. If collection or model analysis fails, the report preserves known evidence without inventing a diagnosis. [Incident handler](project-1-cloud-foundation/terraform/ai_log_summarizer.py)

For security triage, AI may suggest a priority, but a fixed severity rule takes precedence. The live sample produced a P3 recommendation and a P1 enforced decision; both were recorded so an investigator could see why the model's suggestion was not followed. In a later AWS exercise, two controlled fallbacks triggered a CloudWatch alarm that reached the encrypted test subscriber. [Decision logic](project-3-cloud-governance/security-admin/ai_incident_analyzer.py) · [Live alarm receipt](project-3-cloud-governance/evidence/live-finding-lifecycle.json)

For delivery, I wanted automation to prove what a client receives, including the exact Git revision. GitHub Actions uses temporary AWS credentials through OIDC, builds versioned images and checks the release through HTTPS. It distinguishes the wrong version from a deployment whose containers cannot stabilize. The newer database-aware checks were exercised with simulated workflow responses after the AWS runtime was retired. [Deployment workflow](.github/workflows/ecs-project2-deploy.yml)

For cost analysis, I built a weekly report that reads AWS Cost Explorer, ranks spending by service and asks the model for evidence-backed recommendations. If the model is unavailable, the recorded spending still supports a deterministic review of the highest-cost service. The shared account hosted both the lab and RSVP Society; reliable project-level allocation requires cost allocation tags before recommendations can be evaluated as platform-specific savings. [Cost analysis implementation](project-3-cloud-governance/finops-ai/cost_analyzer.py)

## From container releases to operating Kubernetes

The Kubernetes project brings the same verification approach to the cluster itself.

I started with an application packaged in Helm, then tested the difference between a process that is alive and a service that is ready to answer requests. A separate fault release pointed to a missing database fixture: the health endpoint still responded, but readiness failed and the faulty pod was excluded from ready endpoints. With Argo CD owning the release, I introduced changes through real Git commits, verified reconciliation and used a Git revert to restore the working configuration.

Networking was the part that felt most familiar. A namespace alone does not block communication. I configured default-deny ingress and egress, added specific HTTP, DNS and telemetry paths, and used node-local Hubble to verify forwarded traffic and policy denials. The intent was to demonstrate both that the application still worked and that the unauthorized connection actually failed for the intended reason.

That also changed how I approached monitoring. I needed to see real request errors, latency, traces and alerts without making the Collector part of the request's critical path. I triggered application errors, watched the alert fire and clear, removed the Collector and verified that reservations could still be read. Finally, I deleted a pod, reverted a faulty Git revision and paused a worker to measure recovery. The worker was restored and service resumed, but requests did time out during the drill. [Kubernetes implementation and evidence](project-4-kubernetes-platform/README.md)

## The decisions behind the architecture

The business migration taught me that a good design is not necessarily the one with the most components. I used additional infrastructure in the lab when it gave me something meaningful to test.

| Decision | Why I made it | Trade-off |
|---|---|---|
| **Keep RSVP Society serverless; retain three-tier AWS in the lab** | Meet the business's needs and preserve freedom to test failures | Separate architectures and operating expectations |
| **Public HTTPS entry points with private applications and database** | Expose only the intended request path | More routing, firewall and identity coordination |
| **One NAT gateway per Availability Zone** | Avoid dependence on one zone for private outbound traffic | Higher baseline cost |
| **Multi-AZ RDS and encrypted backups** | Exercise database redundancy and recoverable data | Higher running cost; a restored database is not automatically a restored application |
| **ECS Fargate** | Concentrate on releases, networking and capacity management | Less control over container hosts |
| **OIDC, immutable Git-revision images and separate release ownership** | Scope deployment credentials to a job and identify the software actually serving | Image lifecycle and a deliberate handoff between Terraform and application delivery |
| **AI-assisted analysis with validation and fixed policy** | Make incomplete evidence useful without authorizing remediation | Model suggestions remain provisional; fallback behavior must be tested |
| **Six-account governance blueprint** | Explore separation of duties without creating unnecessary accounts | Policy testing offline does not establish live cross-account enforcement |
| **kind with run-local Git and default-deny policies** | Reproduce Kubernetes operations without cloud credentials or a persistent cluster | One runner VM; not multi-host availability |
| **Short-lived, single-region AWS exercises** | Keep measured recovery and failure testing financially sustainable | No whole-region recovery or sustained production-capacity demonstration |

## Reproducing the work

Each project has its own README with implementation details, verification commands and links to the recorded exercises.

- [Repository CI](.github/workflows/ci.yml) runs Python tests, Ruff, dependency audits, Terraform validation and policy tests, TFLint, container checks and Trivy. The local archive provider generates the actual three AI Lambda packages and CI checks their members, bytes and syntax. The [infrastructure review](shared/checkov-review.md) documents the 38 advisory Checkov findings; Trivy excludes unfixed findings rather than claiming there are no vulnerabilities.
- [Kubernetes replay](.github/workflows/project4-ci.yml) runs for relevant same-repository pull requests into main and can be run manually from main. Each run starts with dependency and runner-isolation checks, then validates the live cluster, application, GitOps, network boundaries, telemetry and recovery. It collects checksummed evidence and verifies the cluster is removed. The [archive index](project-4-kubernetes-platform/evidence/README.md) ties measurements to the exact audited revisions.
- The AWS release workflows require an explicit manual dispatch. Applying AWS infrastructure incurs costs and belongs in an isolated lab environment, not the business's production account.

The point of the platform is the same discipline I use when troubleshooting a network: understand the path and dependencies, make changes traceable, investigate actual failures, and verify the result. Each project extends that approach into a different part of cloud infrastructure.

---

**Josh Holman** — Network / Cloud Infrastructure Engineer

[MIT License](LICENSE)
