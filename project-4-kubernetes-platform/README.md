# Project 4 — Kubernetes platform engineering

## Phase 2 scope

An ephemeral, three-node kind cluster on the standard GitHub-hosted Linux runner. Cilium provides the CNI using Kubernetes IPAM and VXLAN; kube-proxy remains responsible for services. Helm packages the existing Project 2 Flask/Gunicorn container and existing read-only SQLite fixture. Neither Project 2 source nor its Dockerfile is copied into this project.

The workflow consumes the existing Project 2 Dockerfile and source. A fail-closed temporary Dockerfile pins its Python base digest, exact Debian upgrades and complete Python package versions from the validated Phase 2 run. The regression environment uses its own complete version lock. Both builds verify installed inventories against the committed locks; the original Project 2 Dockerfile and dependencies remain unchanged. The pinned base supplies all other Debian packages, and the full final OS inventory is verified. Artifact hashes and OCI config identity are recorded and checked on both worker nodes; nothing is pushed to a registry.

These are version locks, not a hermetic binary supply chain: PyPI wheel hashes and an immutable Debian repository snapshot are not pinned. A missing version or inventory mismatch fails the workflow rather than advancing to cluster creation.

## Execution and safety boundaries

- The branch-only workflow requires a successful runner preflight before creating a named kind cluster. No AWS credentials, Terraform execution, production endpoints or public Service are used.
- The Kubernetes API binds to loopback and uses a dedicated temporary kubeconfig. Nodes share the runner VM; this is not a physical HA environment.
- Kubernetes 1.36.4 uses kind 0.33.0's published node digest. The older patch is chosen for the published reproducible image, not as a recommendation to run an exposed production cluster.
- Cilium 1.20.6 uses upstream release image digests and the verified Helm archive hash. Phase 2 deferred Hubble and L7 enforcement; use the CLI's scoped no-policy connectivity test, not a claim of full conformance.
- GitHub Actions uses read-only contents permissions and the standard public-repository runner. No registry publication or cloud-resource creation.
- Always-run teardown checks that the named cluster and labelled node containers no longer exist. Before teardown, an always-run collector captures allowlisted node, pod, event, Deployment, EndpointSlice and DaemonSet status fields; it excludes raw logs, free-text messages, Secret objects, annotations, environment and kubeconfig contents. The diagnostics and all other evidence are recursively checksummed.

## Acceptance

Required: runner gate, 3 Ready nodes, Cilium status and scoped connectivity assessment, Helm lint/template/server-side dry-run, 2 Ready replicas on separate workers, exact version/environment/fixture via both pods and ClusterIP, deliberate missing-fixture failure without liveness restarts, exact matching fault EndpointSlice with explicit unready/non-serving/non-terminating conditions (two observations), applicable existing Python regression tests and fault-assertion unit regressions, and verified automatic teardown.

The exact independently validated historical archive and its checksum manifests are preserved in [evidence/](evidence/README.md). Current results and sanitized evidence are attached to the workflow runs. This documentation does not claim success until those runs have completed. Phase 2 did not include Phase 4 or later phases.

The temporary workflow on the active Project 4 development branch triggers only on that branch; permanent CI integration remains out of scope.

## Phase 3 — Argo CD and GitOps

Argo CD Core 3.6.7 (community Helm chart 10.20.13, pinned archive SHA-256 and OCI image digests) reconciles the same RSVP chart into the distinct, restricted `rsvp-gitops` namespace. The chart is bootstrapped from the exact checked-out commit into a run-local bare Git repository with a real commit history. A Git daemon on the private kind Docker network serves the repository read-only; it does not publish a port, use production credentials, or need GitHub write access. Runner-side commits change desired state locally; Argo CD alone applies Git revisions to the target workload. This is a reproducible lab transport, not an internet-facing Git service or a GitHub webhook integration. The Core install intentionally omits the web/API server, SSO, notifications and active ApplicationSet controller; no external Argo CD UI is exposed.

The controller is bound to a namespace Role for deployments, services and ConfigMaps, with read-only supporting resources. A namespace-scoped in-cluster registration and AppProject limit it to the run's exact Git source, the local API and the intended namespace. The workflow verifies actual Kubernetes authorization and a rejected out-of-project Application. All controller, repo-server and Redis images are pinned; no remote cluster is registered and Redis is an internal ephemeral dependency.

Acceptance extends (not replaces) Phase 2: automated initial sync at an exact Git revision; Argo CD self-heals an observed live replica count change; a new Git commit changes desired replicas and creates a ConfigMap; a Git revert restores two replicas and automatically prunes the ConfigMap; an invalid Git revision is independently rendered to confirm its guard, then an explicit comparison-only hard refresh invalidates Argo CD's manifest cache and verifies the expected Helm rendering error without modifying the healthy deployment, and a second revert recovers Synced/Healthy. The final replicas are verified against the loaded OCI image and exact SQLite fixture. The local Git bundle records the replayable desired-state history, and sanitized status/evidence is recursively checksummed before automatic teardown of the cluster and private Git daemon.

Both approved historical Phase 2 archives (44 and 61 checksums) are permanently preserved and reverified on every Phase 3 run. A green workflow and current run evidence are required before claiming Phase 3 success. No merge or production change is authorized by this branch.

## Phase 4 — Network security and Hubble

The platform applies namespace-wide ingress and egress default-deny policies before RSVP workloads are created in `rsvp-lab` and `rsvp-gitops`. The only workload exceptions are TCP/8080 between pods with the exact reservation release labels in the same namespace and TCP/UDP 53 to the CoreDNS pods in kube-system. Fault-release pods receive no exception; kubelet-local probes are outside standard Kubernetes NetworkPolicy isolation. The application uses the local read-only SQLite fixture, so no database or AWS egress is required. Argo CD's own control-plane namespace, Cilium, CoreDNS and its run-local Git daemon are outside the workload policy boundary; no controller permission is expanded to manage these platform-owned policies.

Hubble runs inside the already pinned Cilium agent on each node. No relay, UI, additional image, public listener or L7 proxy is introduced. The original no-policy Cilium regression remains scoped to its test namespace, followed by Helm and full GitOps acceptance under the workload policies. A temporary restricted probe namespace runs the same verified local application image as a TCP/HTTP server to test both unauthorized ingress and egress independently. Probes match the authorized release labels outside the trusted namespace. Each successful peer connection and rejected cross-namespace connection must be accompanied by exact source/destination pod/IP, client source port, destination TCP port and Hubble verdict; denials must be POLICY_DENIED in the relevant direction, not generic connection failures. The probe records, sanitized matching Hubble flows and policy specifications are checksummed with the remaining evidence. The live GitOps application must remain Synced/Healthy after tests. All run-scoped resources are destroyed automatically.

This is workload namespace isolation, not a claim of whole-cluster isolation, protection against privileged node traffic, DNS exfiltration through permitted DNS, L7 authorization, or production readiness. Phase 4 requires a successful complete CI run and independent audit before Phase 5. No merge to main is authorized.
