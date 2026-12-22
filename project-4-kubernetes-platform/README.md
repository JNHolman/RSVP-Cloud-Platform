# Project 4 — Kubernetes platform engineering

## Phase 2 scope

An ephemeral, three-node kind cluster on the standard GitHub-hosted Linux runner. Cilium provides the CNI using Kubernetes IPAM and VXLAN; kube-proxy remains responsible for services. Helm packages the existing Project 2 Flask/Gunicorn container and existing read-only SQLite fixture. Neither Project 2 source nor its Dockerfile is copied into this project.

The workflow consumes the existing Project 2 Dockerfile and source. A fail-closed temporary Dockerfile pins its Python base digest, exact Debian upgrades and complete Python package versions from the validated Phase 2 run. The regression environment uses its own complete version lock. Both builds verify installed inventories against the committed locks; the original Project 2 Dockerfile and dependencies remain unchanged. The pinned base supplies all other Debian packages, and the full final OS inventory is verified. Artifact hashes and OCI config identity are recorded and checked on both worker nodes; nothing is pushed to a registry.

These are version locks, not a hermetic binary supply chain: PyPI wheel hashes and an immutable Debian repository snapshot are not pinned. A missing version or inventory mismatch fails the workflow rather than advancing to cluster creation.

## Execution and safety boundaries

- The branch-only workflow requires a successful runner preflight before creating a named kind cluster. No AWS credentials, Terraform execution, production endpoints or public Service are used.
- The Kubernetes API binds to loopback and uses a dedicated temporary kubeconfig. Nodes share the runner VM; this is not a physical HA environment.
- Kubernetes 1.36.4 uses kind 0.33.0's published node digest. The older patch is chosen for the published reproducible image, not as a recommendation to run an exposed production cluster.
- Cilium 1.20.6 uses upstream release image digests and the verified Helm archive hash. Hubble and L7 enforcement are deferred; use the CLI's scoped no-policy connectivity test, not a claim of full conformance.
- GitHub Actions uses read-only contents permissions and the standard public-repository runner. No registry publication or cloud-resource creation.
- Always-run teardown checks that the named cluster and labelled node containers no longer exist. Before teardown, an always-run collector captures allowlisted node, pod, event, Deployment, EndpointSlice and DaemonSet status fields; it excludes raw logs, free-text messages, Secret objects, annotations, environment and kubeconfig contents. The diagnostics and all other evidence are recursively checksummed.

## Acceptance

Required: runner gate, 3 Ready nodes, Cilium status and scoped connectivity assessment, Helm lint/template/server-side dry-run, 2 Ready replicas on separate workers, exact version/environment/fixture via both pods and ClusterIP, deliberate missing-fixture failure without liveness restarts, exact matching fault EndpointSlice with explicit unready/non-serving/non-terminating conditions (two observations), applicable existing Python regression tests and fault-assertion unit regressions, and verified automatic teardown.

The exact independently validated historical archive and its checksum manifests are preserved in [evidence/](evidence/README.md). Current results and sanitized evidence are attached to the workflow runs. This documentation does not claim success until those runs have completed. Phase 3 (Argo CD) and later phases are excluded.

The development-branch trigger is unchanged; permanent CI integration is out of scope.
