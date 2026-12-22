# Project 1 — Cloud Foundation

When I moved RSVP Society to a lighter serverless design, I kept the original three-tier AWS architecture as a place to learn. Cloud Foundation is the starting point for the rest of the platform: an HTTPS entry point, private application servers and a private database, built with Terraform.

My network engineering background made the complete request path the focus. I followed requests through the application and database, investigated a failure using CloudWatch logs, and restored data from encrypted backups.

The working private database and application became the foundation for [Project 2](../project-2-ecs-cicd/README.md).

[Back to the platform story](../README.md) · [The container release built on this foundation](../project-2-ecs-cicd/README.md)

## Following a request through AWS

~~~mermaid
flowchart TB
    guest["Guest's browser"] -->|"HTTPS"| alb["Public load balancer · TLS + AWS WAF"]
    subgraph vpc["Foundation VPC"]
      alb --> web["Private EC2 application · two Availability Zones"]
      web -->|"Scoped IAM database reader + MySQL over TLS"| rds[("Private encrypted Multi-AZ RDS")]
    end
    web --> logs["CloudWatch application logs"]
    alb --> alarms["Health checks + CloudWatch alarms"]
    alarms --> analysis["EventBridge → investigation Lambda"]
    logs --> analysis
    analysis -->|"Bounded, redacted context"| ai["AI assessment"]
    analysis --> records["Encrypted S3 report + DynamoDB index"]
    records --> notify["SNS → encrypted SQS test subscriber"]
    rds --> recovery["Snapshots · point-in-time recovery · AWS Backup"]
~~~

The load balancer is the public front door. AWS WAF filters suspicious web requests there. Private EC2 servers run the application in two Availability Zones, so it isn't tied to a single data-center location. The RDS database has no public endpoint. The servers use their assigned AWS identity to authenticate and make an encrypted MySQL connection. Their network rules allow only the traffic needed along that path.

Terraform defines the network, security, monitoring and recovery configuration. I verified the HTTPS request path through to a known reservation record in private RDS.

### What I verified at the network edge

The development exercise provided a useful set of checks beyond “the page loads.” The load balancer was protected by an issued ACM certificate and served HTTPS. Its two healthy private EC2 targets were in separate Availability Zones, without public instance addresses. A harmless test request containing an XSS pattern received an HTTP 403 from the associated WAF, and VPC Flow Logs plus application logs were available for troubleshooting.

[First deployment observations](evidence/2026-11-08.md) · [Network design](terraform/vpc.tf) · [Web ingress and health checks](terraform/alb.tf) · [WAF rules](terraform/waf.tf)

## Live integration on November 8

I deployed the Flask reservation service against private RDS, inserted test records and read them back through the EC2 application. Later, the ECS version of the same service accessed that database from a separate VPC. Both HTTPS endpoints returned the same three records. That confirmed two distinct private network and identity paths to the same data.

The first EC2 rollout failed before the application started: Gunicorn couldn't open the stderr path configured in systemd. I corrected the logging path and repeated the rollout. The load balancer's health metrics captured the transition from unhealthy to healthy targets.

![Recorded load balancer target health during the EC2 rollout](evidence/live-target-health.png)

[Read the live reservation response](evidence/live-rds-reader.png) · [Integration and recovery evidence](evidence/live-recovery.json) · [Earlier HTTPS, WAF and network observations](evidence/2026-11-08.md)

### AI incident analysis

I built a Python Lambda handler to gather CloudWatch logs around an alarm and use AI to summarize the incident evidence and recommended checks.

For the live exercise, I triggered the load balancer's 5xx alarm and collected 77 entries from its CloudWatch log window, including actual 503s from the earlier rollout.

The logs recorded three failed health checks followed by healthy responses at 23:19:59 UTC. The model identified an Apache-to-backend connection failure and recommended checking the application. I had separately traced the startup issue to Gunicorn's systemd logging path.

The report recommends verifying the application endpoint, reservation data and load balancer target health.

~~~mermaid
sequenceDiagram
    participant A as Alarm / EventBridge
    participant L as Investigation Lambda
    participant C as CloudWatch Logs
    participant M as AI model
    participant S as Encrypted S3 + DynamoDB
    participant Q as SNS / encrypted SQS
    A->>L: Alarm state, reason and event time
    L->>C: Read the event-time log window
    C-->>L: 77 entries in recorded exercise
    L->>M: Redacted context and bounded sample
    M-->>L: Likely explanation and next checks
    L->>L: Validate response or use fallback
    L->>S: Save report and index
    L->>Q: Send stored report reference
~~~

I then bounded collection to 120 entries, retained pattern-masked log text in the encrypted report, and limited the external model request to alarm metadata, collection status, HTTP-status counts and connection-refusal counts. The handler validates the returned fields and confidence, uses a low-confidence fallback if the model or collection fails, and preserves the investigation record. Offline tests verified the updated payload boundary, replay handling, one-failure-in-15-minutes CloudWatch alert and first-message dead-letter alarm.

The live model response passed schema validation. The report was stored in KMS-encrypted S3, indexed in DynamoDB and delivered as a reference through SNS to an encrypted SQS test subscriber. The engineer owns the investigation and remediation.

[Saved incident and delivery record](evidence/live-incident.json) · [Investigation handler](terraform/ai_log_summarizer.py) · [Alarm and integration configuration](terraform/ai-logs.tf)

## Recovery evidence

I tested several recovery paths by reading known data from the recovered databases.

| Exercise | Observed result | Verification |
|---|---|---|
| **Encrypted RDS snapshot** | **10m 02s** from restore request to successful query | Known row returned by the private restored database |
| **Point-in-time recovery** | **13m 50s** to a TLS-verified read | The row before the selected checkpoint was present; the later row was absent |
| **AWS Backup restore** | Restore job completed in **16m 48s** | A later private database query verified usable data independently of job completion |
| **Multi-AZ failover** | RDS reported **19.85s** between operation start and completion | RDS failover operation duration |

[Recorded recovery observations](evidence/live-recovery.json) · [Point-in-time recovery evidence](evidence/live-pitr.json) · [Earlier snapshot restore timeline](evidence/2026-11-08.md#recovery-timeline) · [RDS configuration](terraform/rds.tf)

The point-in-time exercise confirmed the earlier record was present and the record written after the selected recovery point was absent, demonstrating the intended recovery point.

## Engineering decisions and trade-offs

I invested in redundant infrastructure, private access and encrypted recovery to exercise operational reliability and its cost trade-offs.

| Choice | Why I made it | What I had to accept |
|---|---|---|
| **Public load balancer, private application and RDS** | Guests need access to a website, not direct access to its servers or database | More routes and security rules to maintain; private egress and redundancy cost money |
| **Two Availability Zones and Multi-AZ RDS** | An individual instance or zone should not be the whole service's single point of failure | Database and network redundancy increase running cost; client recovery still needs testing |
| **NAT Gateway per Availability Zone** | Private outbound traffic in one zone doesn't depend on a gateway in the other zone | More baseline cost than one shared NAT Gateway |
| **Role-based database authentication over TLS** | A working route and a valid database permission are separate requirements | The task or instance role, database user and certificate verification must all be correct |
| **Evidence captured around alarm time** | The useful logs may be several minutes before anyone starts investigating | Event-time windows and collection limits can miss evidence; the report must say what was and wasn't available |
| **Bounded, advisory AI** | Summaries can speed up the first pass without turning uncertainty into an automatic change | Human-owned investigation, verification and remediation |
| **Restore and query real data** | A completed AWS job is weaker evidence than a successful application-relevant read | Application cutover and client verification remain separate recovery steps |

### Protecting a real business while testing failures

Dedicated development resource names, separate Terraform state keys, scoped access and the delegated cloud DNS area isolate the lab from RSVP Society. I reviewed change plans against production resource ownership before applying or destroying infrastructure.

Terraform destruction guards protect the KMS keys used by encrypted snapshots and other retained recovery assets. A snapshot that survives teardown but loses its decryption key cannot be restored.

### What this led to

By the end of these exercises I had a working private application path, a recorded incident investigation and data I could read from restored databases. I used the same application in [Project 2 — ECS & CI/CD](../project-2-ecs-cicd/README.md), where I concentrated on the release process rather than rebuilding the foundation.
