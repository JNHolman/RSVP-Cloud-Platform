# Terraform dependency freeze

Keep Terraform 1.6.6 and the provider versions from the [November 11 CI run](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/42986932601): AWS 5.65.0, Archive 2.4.2, TLS 4.0.6.

Use `terraform init -lockfile=readonly` in CI and locally. Do not run `init -upgrade` during the freeze.

## Checksums

- AWS and TLS ZIP digests match the official release manifests. Linux amd64 and macOS amd64/arm64 content hashes were calculated from ZIPs after verifying their SHA-256 digests in the [isolated verification run](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/48319031992). No provider binaries were executed in that job. Independent pre-incident AWS/TLS checksums have not been recovered.
- Archive hashes are from the [April 2024 lock file example](https://discuss.hashicorp.com/t/trying-to-run-terraform-validate-with-tf-plugin-cache-dir-set/64632).

[HashiCorp advisory](https://discuss.hashicorp.com/t/78844)
