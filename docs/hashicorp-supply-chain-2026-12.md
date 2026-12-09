# Terraform dependency freeze

Keep Terraform 1.6.6 and the provider versions from the [November 11 CI run](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/42986932601): AWS 5.65.0, Archive 2.4.2, TLS 4.0.6.

Use `terraform init -lockfile=readonly`. Avoid provider upgrades until HashiCorp clears the freeze.

## Checksum sources

All hashes in the 11 lock files match these pre-incident commits:

- AWS: [Rust infrastructure](https://github.com/rust-lang/simpleinfra/blob/c2bb10bfdb2f75a2de9fbaa24253350f4d2eec7b/terraform/bors/.terraform.lock.hcl) (2026-01-15), [OpenMRS](https://github.com/openmrs/openmrs-contrib-itsm-terraform/blob/1d6d425202f8ffefd7bac97e4adebfb59abd1ddd/.terraform.lock.hcl) (2026-04-23).
- TLS: [GOV.UK One Login](https://github.com/govuk-one-login/authentication-api/blob/65090b9b3d20c620b1a6385631ce30e67b9be6ba/ci/terraform/oidc/.terraform.lock.hcl) (2025-02-05).
- Archive: [LM Academy](https://github.com/lm-academy/terraform-course/blob/a89f82762b9358e2016c4c4064243d9514ad716b/proj03-import-lambda/.terraform.lock.hcl) (2024-03-25), [Google Cloud](https://github.com/GoogleCloudPlatform/solutions-floating-ip-patterns-terraform/blob/137a2b3006e0c992e220226b73d90b1ae8452021/6-routes-keepalived/.terraform.lock.hcl) (2024-06-18), [AWS samples](https://github.com/aws-samples/sagemaker-custom-project-templates/blob/9c6e3ba8ab76bd73c20bde9c84a60f44f6fa1d44/mlops-terraform-cloud/.terraform.lock.hcl) (2024-08-13).

[Archive verification run](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/48319031992) | [Terraform CI](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/48319270384) | [HashiCorp advisory](https://discuss.hashicorp.com/t/78844)
