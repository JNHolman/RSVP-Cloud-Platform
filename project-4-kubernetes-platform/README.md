# Project 4 — Kubernetes platform engineering

## Phase 2 scope

An ephemeral, three-node kind cluster on the standard GitHub-hosted Linux runner. Cilium provides the CNI using Kubernetes IPAM and VXLAN; kube-proxy remains responsible for services. Helm packages the existing Project 2 Flask/Gunicorn container and existing read-only SQLite fixture. Neither Project 2 source nor its Dockerfile is copied into this project.

The workflow uses the same Dockerfile with a temporary build-only copy that replaces its base image tag with the reviewed digest. Existing direct Python dependency pins remain in effect; the existing Dockerfile's apt and transitive dependency resolution is not a hermetic lock. The workflow records installed package versions and actual image archive SHA256, Docker-reported ID and independently hashed OCI config digest; the same archive is loaded into kind and CRI image identity is checked on both workers. It never pushes the application image to any registry.

## Execution and safety boundaries

- The branch-only workflow requires a successful runner preflight before creating a named kind cluster. No AWS credentials, Terraform execution, production endpoints or public Service are used.
- The Kubernetes API binds to loopback and uses a dedicated temporary kubeconfig. Nodes share the runner VM; this is not a physical HA environment.
- Kubernetes 1.36.4 uses kind 0.33.0's published node digest. The older patch is chosen for the published reproducible image, not as a recommendation to run an exposed production cluster.
- Cilium 1.20.6 uses upstream release image digests and the verified Helm archive hash. Hubble and L7 enforcement are deferred; use the CLI's scoped no-policy connectivity test, not a claim of full conformance.
- GitHub Actions uses read-only contents permissions and the standard public-repository runner. No registry publication or cloud-resource creation.
- Always-run teardown checks that the named cluster and labelled node containers no longer exist. Evidence is restricted to non-secret test outputs, not kubeconfigs or credentials.

## Acceptance

Required: runner gate, 3 Ready nodes, Cilium status and scoped connectivity assessment, Helm lint/template/server-side dry-run, 2 Ready replicas on separate workers, exact version/environment/fixture via both pods and ClusterIP, deliberate missing-fixture failure without liveness restarts, applicable existing Python regression tests, and verified automatic teardown.

The authoritative results and sanitized evidence are attached to the workflow runs. This documentation does not claim success until those runs have completed. Phase 3 (Argo CD) and later phases are excluded.
