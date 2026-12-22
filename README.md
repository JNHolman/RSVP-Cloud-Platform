# RSVP Cloud Platform

**Cloud infrastructure, secure delivery and Kubernetes platform engineering — tested through controlled failures and measured recovery.**

I built this platform around a real problem from my event business, [RSVP Society](https://github.com/JNHolman/rsvp-society). As a network engineer, I wanted to apply the same discipline I use in troubleshooting enterprise networks to cloud services: trace the request path, isolate failure domains, verify changes and prove recovery.

The business eventually moved to a lighter serverless architecture. I kept the original application and infrastructure as an independent engineering lab, then extended it into container delivery, AI-assisted operations, cloud governance and Kubernetes. This repository is the lab, **not the production RSVP Society deployment**.

## Results at a glance

| Engineering exercise | Measured result | Evidence |
|---|---|---|
| Private cross-VPC application connectivity | EC2 and ECS read the same three test database records | [Live cross-VPC reads](project-2-ecs-cicd/README.md#crossing-the-network-boundary) |
| Wrong-version ECS release | Previous release verified in **3m 23s** | [Release recovery](project-2-ecs-cicd/README.md#live-integrated-release-on-november-8) |
| Unhealthy ECS release | Previous working revision restored in **13m 47s** | [Circuit breaker](project-2-ecs-cicd/README.md#two-ways-to-reject-a-release) |
| Encrypted RDS restore | Expected test row read in **10m 02s** | [Recovery evidence](project-1-cloud-foundation/README.md#recovery-evidence) |
| ECS scale-out | **2 → 3 tasks** during 1,625 requests | [Scaling evidence](project-2-ecs-cicd/evidence/live-scaling.json) |
| AI incident analysis | **77** log entries collected; AI-generated report and encrypted test notification | [Incident receipt](project-1-cloud-foundation/evidence/live-incident.json) · [Evidence boundary](project-1-cloud-foundation/README.md#ai-incident-analysis) |
| AI security triage | Model suggested P3; policy enforced **P1** | [AWS exercise](project-3-cloud-governance/evidence/aws-incident-exercise.json) |
| Kubernetes network security | **5 allowed / 8 denied** paths; **106** correlated Hubble records | [Audited evidence](project-4-kubernetes-platform/evidence/README.md) |
| Kubernetes pod replacement / Git revert / worker rescheduling | **3.34s / 8.21s / 61.50s** | [Resilience run](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51139193517) |
| Kubernetes regression and cleanup | **228 repository and lab tests**, **201 evidence checksums** verified; teardown passed | [Audited Phase 6](project-4-kubernetes-platform/README.md#results) |

AWS results came from short-lived, controlled AWS exercises. Kubernetes results came from an isolated three-node kind cluster, independently audited at the exact Phase 6 commit. These durations have different measurement boundaries; they are not interchangeable recovery-time guarantees. Seven of 19 worker-failure requests timed out.

## Architecture

~~~mermaid
flowchart LR
    U["Test client"] --> ALB1["HTTPS ALB + WAF"]
    U --> ALB2["HTTPS ALB + WAF"]
    subgraph AWS["AWS lab · Projects 1 and 2"]
        ALB1 --> EC2["Private EC2 / Auto Scaling"]
        ALB2 --> ECS["Private ECS Fargate"]
        EC2 --> DB[("Private Multi-AZ RDS")]
        ECS -->|"VPC peering · restricted reader"| DB
        CI["GitHub Actions · OIDC"] --> ECS
        EC2 --> CW["CloudWatch · alarms"]
        CW --> AI["Bounded AI analysis"]
        AI --> E["Encrypted report · SNS"]
    end
    subgraph K8s["Isolated Kubernetes lab · Project 4"]
        G["Run-local Git"] --> A["Argo CD"]
        A --> P["Helm · reservation pods"]
        P --> F[("Read-only SQLite fixture")]
        P --> O["OpenTelemetry Collector"]
        O --> M["Prometheus · Grafana"]
        C["Cilium · Hubble"] --- P
    end
    CI -. "Same application source" .-> P
~~~

The ECS and EC2 applications share a private RDS database using scoped access; the Kubernetes lab reuses the reservation application but never connects to AWS. Project 3 is an offline multi-account governance blueprint with a separately exercised AWS security-triage path.

## Four engineering projects

| Project | Engineering focus | Stack |
|---|---|---|
| [1. Cloud Foundation](project-1-cloud-foundation/README.md) | VPC routing, private subnets, zonal NAT, protected ingress, IAM, recovery and incident investigation | AWS VPC, EC2, ALB, WAF, RDS, KMS, CloudWatch, Lambda, Terraform |
| [2. ECS & CI/CD](project-2-ecs-cicd/README.md) | Private container delivery, immutable release identity, database-aware verification, rollback and scale-out | ECS Fargate, ECR, GitHub Actions, OIDC, Terraform, Trivy |
| [3. Cloud Governance](project-3-cloud-governance/README.md) | Separation of duties, audit retention, guardrails, AI security triage and cost analysis | Organizations, SCPs, IAM Identity Center, CloudTrail, Security Hub, GuardDuty, DynamoDB |
| [4. Kubernetes Platform Engineering](project-4-kubernetes-platform/README.md) | Helm packaging, Argo CD reconciliation, default-deny networking, flow verification, telemetry and failure recovery | Kubernetes (kind), Helm, Argo CD, Cilium, Hubble, Prometheus, Grafana, OpenTelemetry |

## What I built and why

- **Cloud networking and security:** separate application VPCs, bidirectional peering routes, scoped security groups and private database access. Verify actual data reads, not just route reachability.
- **Controlled delivery:** GitHub Actions uses short-lived AWS credentials through OIDC. Release checks verify the exact Git revision and expected database response; failed deployments roll back and verify the previous release.
- **AI-assisted operations:** allowlisted model inputs, credential redaction, sanitized error categories, validated model responses, durable incident replay and predictable fallback. A fixed severity policy overrides AI recommendations; the model cannot remediate infrastructure.
- **Kubernetes operations:** two reservation replicas, distinct readiness and liveness probes, real Git commit/revert reconciliation, namespace ingress and egress default-deny policies, explicit allowed paths and exact Hubble verdicts.
- **Observability and resilience:** correlated traces, request rate/errors/latency, alert firing and clearing, collector outage testing, pod replacement and worker-loss recovery. Every run collects allowlisted evidence and verifies teardown.

## Reproduce and review

Start with each project's README for prerequisites, commands and evidence. The AWS exercises incur costs if infrastructure is applied; do not apply the Terraform against the production business account.

- **CI:** [repository quality gates](.github/workflows/ci.yml) run Python tests, Ruff, dependency audit, Terraform format/validate, local Lambda archive generation and content verification, TFLint, policy tests, container smoke tests and a Trivy scan. [Checkov](shared/checkov-review.md) is advisory: the reviewed baseline contains 38 outstanding check/resource findings, not zero. Trivy excludes unfixed findings; a passing scan is not a vulnerability-free claim.
- **Kubernetes:** [Project 4 workflow](.github/workflows/project4-ci.yml) runs on same-repository PRs targeting `main` that change the lab, its application or workflow, and supports manual replay from `main` on a GitHub-hosted Linux runner. It uses pinned versions, verifies dependency inventories, requires runner isolation and automatically removes the cluster, node containers, Git daemon and temporary kubeconfig.
- **Evidence:** [AWS incident and recovery](project-1-cloud-foundation/evidence/2026-11-08.md), [ECS delivery](project-2-ecs-cicd/evidence/2026-11-08.md), [security alert lifecycle](project-3-cloud-governance/evidence/live-finding-lifecycle.json) and [Kubernetes archive index](project-4-kubernetes-platform/evidence/README.md). Measurements are tied to the original exercise or exact audited commit.

## Engineering boundaries

- The AWS lab is not a continuously running enterprise production environment. The test alarm was manually triggered; the AI analysis did not establish the original startup root cause. The current aggregate-only model input, expanded redaction and category-only fallback error records were tested offline after the live AWS exercise. Log masking is best-effort, not general data-loss prevention; the current handler does not send raw logs to the model.
- The RDS failover operation took 19.85 seconds; that is not end-to-end client recovery. Restored data was verified, but application cutover was not tested.
- The newer database-aware release checks were exercised with simulated workflow responses; scale-in was not observed. The six-account governance design was validated offline, not deployed across an organization.
- Kubernetes runs on one runner VM. It demonstrates workload namespace isolation and recovery, not EKS, multi-host high availability, whole-cluster authorization or zero downtime. The application version locks do not constitute a fully hermetic binary supply chain.
- AI cost analysis was implemented, but shared-account allocation tags were insufficient to establish lab-only savings. No savings claim is made.

---

**Josh Holman** — Network / Cloud Infrastructure Engineer

[MIT License](LICENSE)
