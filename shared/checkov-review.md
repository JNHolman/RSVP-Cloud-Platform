# Infrastructure security review

The original [CI run](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/42570392336) reported 887 passes, 42 failures and 15 skips. Counts below refer to failed check/resource pairs. Several checks cover the six-account design, which was tested offline. 

| Disposition | Findings | Engineering assessment |
|---|---:|---|
| Corrected | 2 | CKV_AWS_23 on both sides of the peered MySQL connection. The Terraform rules now describe the permitted traffic. Port, direction and peer group were already constrained. |
| Accepted | 2 | CKV_AWS_260 on the public load balancers. Port 80 redirects to HTTPS. |
| Accepted | 12 | CKV2_AWS_62 and CKV_AWS_144 on six S3 buckets each. The design has no consumer for per-object notifications on these buckets. Remote replication of state, audit and operational logs would add another regional copy and custody obligations. Regional disaster recovery for these objects remains a limitation. |
| Accepted | 9 | In the governance design the audit trail archives to S3 without per-delivery SNS (252). IAM Identity Center deliberately grants the assigned administrator group a two-hour AdministratorAccess session (274). The dashboard leaves sensitive responses uncached (120, 225). Lambda integration has no HTTPS backend requiring a stage client certificate (CKV2_AWS_51). The two GET methods and their two CORS OPTIONS methods take no request body (CKV2_AWS_53, four findings). |
| Static-analysis limitation | 4 | The private EC2 port-80 rule names the load balancer group as its source (260). Three IAM checks (109, 111, 356) treated the archive KMS key policy like an identity policy. Its wildcard resource means the attached key. Administration is delegated to the owning account, and service use is constrained by the trail and encryption context. |
| Static-analysis limitation | 6 | MySQL requires secure transport in its attached parameter group (CKV2_AWS_69). Both default internet routes point to NAT; the separate peer routes target the foundation CIDR and security groups restrict database traffic (CKV2_AWS_44, twice). All three WAF configurations attach the AWS Known Bad Inputs managed group (CKV2_AWS_76 twice and 77 once). This establishes configured coverage only. |
| Corrected after review | 2 | CKV_AWS_394. Both VPC roots now take an ordered pair of AZ suffixes. The default preserves the recorded us-east-1a and us-east-1b lab placement. Discovery order can no longer move a subnet. Elsewhere the pair must match the account’s available zones and existing placement; changing it can replace subnets. |
| Accepted for the portfolio | 4 | CKV_AWS_272. Foundation investigation, governance triage, FinOps and the dashboard package reviewed source with Terraform archive hashes. Hashes detect changes but do not authenticate a publisher. A principal able to update function code could install an unsigned package with access to that function’s data and permissions. Enforcing signing would require a signer, signed release artifacts and Lambda signing configuration. |
| Enterprise design limitation | 1 | CKV2_AWS_10. The organization trail specifies encrypted S3 delivery and log-file validation. It has no CloudWatch Logs delivery or trail-based metric alerts. This leaves a detection-latency gap for management events. The single-account EventBridge sample exercises downstream triage only. |

Of the original 42 findings, **4 were corrected, 28 accepted (including the enterprise monitoring limitation), and 10 attributed to static-analysis limitations**. The image scan is separate; two HIGH glibc findings remained on the rebuilt candidate. [Image scan evidence](../project-2-ecs-cicd/evidence/2026-11-08.md#post-demo-image-remediation)

The [later main scan](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51147868617) and [comparison scan](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51154657394) reported **894 passed, 38 failed and 15 skipped**. The failed check/resource pairs match the dispositions above.

## Terraform dependency provenance

Keep Terraform 1.6.6 and the provider versions from the [November 11 CI run](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/42986932601): AWS 5.65.0, Archive 2.4.2, TLS 4.0.6.

Use `terraform init -lockfile=readonly`. Avoid provider upgrades until HashiCorp clears the freeze.

### Checksum sources

All hashes in the 11 lock files match these pre-incident commits:

- AWS: [Rust infrastructure](https://github.com/rust-lang/simpleinfra/blob/c2bb10bfdb2f75a2de9fbaa24253350f4d2eec7b/terraform/bors/.terraform.lock.hcl) (2026-01-15), [OpenMRS](https://github.com/openmrs/openmrs-contrib-itsm-terraform/blob/1d6d425202f8ffefd7bac97e4adebfb59abd1ddd/.terraform.lock.hcl) (2026-04-23).
- TLS: [GOV.UK One Login](https://github.com/govuk-one-login/authentication-api/blob/65090b9b3d20c620b1a6385631ce30e67b9be6ba/ci/terraform/oidc/.terraform.lock.hcl) (2025-02-05).
- Archive: [LM Academy](https://github.com/lm-academy/terraform-course/blob/a89f82762b9358e2016c4c4064243d9514ad716b/proj03-import-lambda/.terraform.lock.hcl) (2024-03-25), [Google Cloud](https://github.com/GoogleCloudPlatform/solutions-floating-ip-patterns-terraform/blob/137a2b3006e0c992e220226b73d90b1ae8452021/6-routes-keepalived/.terraform.lock.hcl) (2024-06-18), [AWS samples](https://github.com/aws-samples/sagemaker-custom-project-templates/blob/9c6e3ba8ab76bd73c20bde9c84a60f44f6fa1d44/mlops-terraform-cloud/.terraform.lock.hcl) (2024-08-13).

[Archive verification run](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/48319031992) | [Terraform CI](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/48319270384) | [HashiCorp advisory](https://discuss.hashicorp.com/t/78844)
