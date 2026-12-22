# Project 3 — Cloud Governance

After building the application path and automating releases, I wanted to look at something that matters just as much in a larger environment: who has the authority to change things, and who gets to review what happened afterward?

That question is familiar from enterprise networking. The person restoring a service shouldn't automatically control the security rules or the audit evidence used to investigate it. I designed a six-account AWS model to show how management, security, logging and workloads could be separated when an organization actually needs those boundaries.

I validated the six-account Terraform architecture and guardrail policies offline, and exercised AI-assisted security triage live in AWS. This kept the governance work isolated from the account changes required for a full organizational rollout.

[Back to the platform story](../README.md)

## Who should control what?

The six accounts have different jobs: **Management** sets the rules, **Security** investigates findings, **Log Archive** keeps audit records, **Shared Services** holds common infrastructure responsibilities, **NonProd** is where teams test changes, and **Prod** is where approved applications run. Cost analysis and the read-only dashboard are functions across the design, not extra accounts.

| Responsibility | Engineering choice | Why it matters |
|---|---|---|
| **Management and identity** | AWS Organizations, organizational units, service control policies and IAM Identity Center permission sets | Access follows a person's role, with organization-level limits beyond workload permissions |
| **Security operations** | Dedicated security administration, GuardDuty and Security Hub patterns, AWS Config aggregation where recording is enabled | Investigators can review findings without needing to administer the application |
| **Audit custody** | Separate log archive and encrypted organization CloudTrail design | A workload operator should not be the sole custodian of the evidence about that workload |
| **Application teams** | Workload account and scoped operational roles | Teams can run services without inheriting organization-wide administrator access |
| **Cost and reporting** | Cost Explorer analysis and read-only dashboard roles | Operational and spending context can be shared without granting blanket write permissions |

~~~mermaid
flowchart TB
    mgmt["Management · policies and identity"]
    mgmt --> sec["Security · findings and triage"]
    mgmt --> logs["Log Archive · encrypted audit records"]
    mgmt --> shared["Shared Services · common infrastructure"]
    mgmt --> test["NonProd · application testing"]
    mgmt --> prod["Prod · approved workloads"]
    test -. "Security findings" .-> sec
    prod -. "Security findings" .-> sec
    test -. "Audit records" .-> logs
    prod -. "Audit records" .-> logs
    sec --> dashboard["Read-only operational view"]
    fin["Cost analysis"] --> dashboard
~~~

*The arrows represent account responsibilities and controlled access.*

Terraform state, encryption keys and deployment roles have distinct owners. A policy only protects accounts placed in the right organizational unit. Existing accounts need deliberate placement in the intended organizational units. AWS Config can only collect security configuration data from accounts that have recording enabled.

### How the guardrails are meant to work

The organization-wide policy prevents member-account departure; additional SCPs protect central logging and security services in the production and nonproduction organizational units. SCPs limit member-account permissions; IAM policies grant access.

IAM Identity Center then provides role-based access for administrators, platform operators and read-only users. The design delegates GuardDuty and Security Hub administration to the security account, while audit records are designed to flow to a separately controlled encrypted log archive. The point is that an application owner can repair a service without automatically becoming its own security auditor.

[Organization policies and attachments](organization/scps.tf) · [Delegated administrator configuration](organization/delegated-admin.tf) · [Offline policy tests](modules/scp-policies/tests/guardrails.tftest.hcl)

The dashboard design puts security and cost summaries in one place. It uses a protected API, a second sign-in check (MFA), web-request filtering and read-only roles. An operator could inspect a finding without permission to change it. The API handles sign-in separately from the roles that read data, making it clearer what each part can access.

[Organization design](organization/organization.tf) · [Guardrail policies](modules/scp-policies/main.tf) · [Security administration](security-admin/securityhub.tf) · [Log archive](log-archive/main.tf) · [Identity Center](identity-center/main.tf) · [Dashboard API design](workload/api.tf)

## Live AWS exercise

I used a controlled AWS exercise to verify whether a critical alert retained its required priority when the AI assessment suggested a lower one.

I sent a CRITICAL sample alert to a private EventBridge bus. The model recognized the event's limited context and recommended a lower priority.

The deterministic severity floor applied P1, keeping critical events at their required investigation priority.

| Stage | What the recorded exercise showed |
|---|---|
| **Incoming signal** | EventBridge received a sample labeled **CRITICAL**, without a named resource or originating product |
| **AI recommendation** | The model proposed **P3**, asking for more information before claiming impact |
| **Enforced decision** | A deterministic severity floor raised the final priority to **P1** |
| **Audit record** | DynamoDB kept both the model's proposal and the priority actually applied |
| **Notification** | SNS delivered the result to an encrypted SQS test subscriber |

[Inspect the model response, policy decision and delivery receipt](evidence/aws-incident-exercise.json)

The handler records both the model's explanation and the policy-enforced decision for the investigator.

Invalid or unavailable model responses fall back to a priority derived from the incoming severity.

The current handler sends hashed references, selected classification fields and severity. It checkpoints completed investigations in DynamoDB, reuses analysis during replay and reassesses on severity changes. Offline tests cover retry behavior: an acknowledgement loss can repeat a notification, and failures before the analysis checkpoint can repeat a model call.

High-priority notifications include a DynamoDB record reference so authorized operators can retrieve the original Security Hub identifiers. The source identifiers stay outside the dashboard index and model request.

On November 10, I invoked the Lambda with a labeled sample finding. Its scoped role wrote to the KMS-encrypted table, encrypted SQS received initial and reopened alerts, and both references resolved to the sample finding. Replay preserved the original analysis timestamp; closure and suppression were recorded.

Two deliberate fallback invocations triggered a CloudWatch alarm and delivered its notification approximately one minute after the second fallback. [Finding lifecycle and alarm receipt](evidence/live-finding-lifecycle.json)

The offline-validated configuration alerts on one fallback within 15 minutes and the first message in the investigation dead-letter queue. A configured SNS topic controls notification delivery.

[Security decision logic](security-admin/ai_incident_analyzer.py) · [Operational event handler configuration](security-admin/ai-operations.tf)

## Governance validation

| Area | Verification |
|---|---|
| **Live in AWS** | Private event delivery, AI assessment, P1 policy floor, stored decisions and encrypted test-subscriber receipt. A separate direct invocation verified source lookup, finding lifecycle and fallback alarm delivery |
| **Offline Terraform/policy checks** | Six-account structure, guardrail policy behavior and code-level boundaries |
| **AWS policy inspection** | IAM Access Analyzer returned **zero findings** for two generated SCP documents |
| **Multi-account rollout design** | Delegated security administration, organization-wide trails, account-level SCPs and cross-account dashboard access |

![Hosted CI result for offline Terraform policy tests](evidence/offline-ci.png)

[Offline policy tests](modules/scp-policies/tests/guardrails.tftest.hcl) · [Policy validation record](evidence/aws-policy-validation.json) · [Governance boundary tests](tests/test_governance_boundaries.py)

[Infrastructure security review and dependency provenance](../shared/checkov-review.md)

The FinOps analyzer reads weekly Cost Explorer data, ranks service spending, validates model recommendations against the recorded data and supplies a deterministic fallback. Project-level spending attribution depends on active cost allocation tags. [Cost analysis code](finops-ai/cost_analyzer.py)

## Engineering decisions and trade-offs

The account design separates security and audit custody from application operations, with explicit identity, state and encryption-key ownership.

| Decision | Benefit | Implementation considerations |
|---|---|---|
| **Six-account governance blueprint** | Shows how management, security, logging and workloads should be separated at scale | Offline policy validation; separate organizational rollout |
| **Separate security and log-archive accounts in the design** | Investigators could use evidence held outside the workload's control | Separate state backends, KMS ownership and cross-account trust |
| **Organization-level policies plus scoped IAM roles** | Application users cannot simply grant themselves exceptions to protected workload guardrails | SCPs restrict permission but don't grant it, and their effect depends on account attachment |
| **Dedicated read roles for the dashboard** | Security and cost data can be inspected without broad write permissions | Scoped cross-account role assumption and API access |
| **Deterministic priority above AI advice** | An incomplete model assessment can't silently lower a critical alert | Human investigation determines impact and remediation |
| **Isolated organizational design** | Protects RSVP Society from changes and costs unrelated to its workload | CloudTrail aggregation, delegated administration and member-account enforcement are rollout stages |

## Where this led next

Cloud Foundation showed what I needed to operate and recover. ECS & CI/CD showed how to change it safely. Governance adds the separation of duties and security decisions around those same kinds of systems. Together, those AWS projects are about more than getting resources running: they're about building something a team can understand, control and trust.

That left another set of questions about operating the container platform itself: how desired state is reconciled, which workloads can communicate, how to observe the service and how to recover after a node fails. I explored those questions using the same reservation application in [Project 4 — Kubernetes Platform Engineering](../project-4-kubernetes-platform/README.md).

[Return to RSVP Cloud Platform](../README.md)
