# HashiCorp supply-chain precaution (HCSEC-2026-64)

## Freeze baseline

The successful [November 11, 2026 CI run](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/42986932601) selected AWS 5.65.0, Archive 2.4.2, TLS 4.0.6, using Terraform CLI 1.6.6. Keep those versions; no provider upgrade is intended.

The 11 provider-using roots now have exact constraints and candidate checksum lock files. The standalone SCP module has no external providers. CI uses read-only lockfile initialization and requires a nonempty lock for each provider-using root.

## Checksum provenance and review gate

- AWS 5.65.0: https://releases.hashicorp.com/terraform-provider-aws/5.65.0/terraform-provider-aws_5.65.0_SHA256SUMS (cached before December 5 by the lookup source).
- Archive 2.4.2: historical April 2024 lock-file example at https://discuss.hashicorp.com/t/trying-to-run-terraform-validate-with-tf-plugin-cache-dir-set/64632 ; official manifest retrieval was unavailable.
- TLS 4.0.6: https://releases.hashicorp.com/terraform-provider-tls/4.0.6/terraform-provider-tls_4.0.6_SHA256SUMS (retrieved after incident; independently corroborate against a known-good pre-incident lock or package before merging).

These are candidate ZIP hashes, not independently verified package signatures. The editing environment cannot run Terraform or download providers. Before merging, compare the entries to known-good local lock files or pre-incident package artifacts; validate all roots with `terraform init -backend=false -input=false -lockfile=readonly` and `terraform validate` in an isolated runner without cloud credentials. Do not replace trusted pre-incident hashes with newly generated hashes solely to make CI pass. Do not deploy until the review and checks succeed.

## Operational controls

Use Terraform CLI 1.6.6 and `terraform init -lockfile=readonly` for local runs, never `init -upgrade` during this freeze. Existing OIDC ECS image deployment workflows are unchanged. Review AWS CloudTrail and local runs for suspicious activity. Resume dependency updates only after vendor clearance and independent review.

Vendor advisory: https://discuss.hashicorp.com/t/78844
