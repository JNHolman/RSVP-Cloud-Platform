# Archived Phase 2 evidence

The original validated run [51079804871](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51079804871) tested commit `960e746e234ae6f6faab10eb7b1576742264402c`. Its artifact ID was `17555528336`. The exact original ZIP (34,209 bytes) is preserved here, not reconstructed from individual files. Run [51082532947](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51082532947) recovered it using a read-only Actions token and verified the outer SHA-256 and all 44 inner SHA-256 checksums. The original artifact's expiration no longer affects this archived copy.

From this directory, verify the outer archive using `sha256sum -c phase2-validated-51079804871.zip.sha256` (or `shasum -a 256 -c ...` on macOS). Extract to a fresh directory; verify its embedded `SHA256SUMS` from that directory with `sha256sum -c SHA256SUMS`. The accompanying external manifest is the exact embedded manifest.

This archive is historical evidence for the validated commit only. Subsequent correction runs have their own build/test results and checksums; do not treat old evidence as validation of new commits.

## Independently approved corrected Phase 2

The corrected run [51083654796](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51083654796) validated commit `92863a78435161e83dfd6f17b65a396f0e7fbf4e`. Artifact ID `17558340968` (44,486 bytes) was recovered byte-for-byte by read-only run [51085633812](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51085633812). The original ZIP and its 61 internal SHA-256 checksums are preserved as `phase2-corrected-51083654796.zip`, `.zip.sha256`, and `.SHA256SUMS`. Verify with `sha256sum -c phase2-corrected-51083654796.zip.sha256`; extract to an empty directory and verify the embedded manifest. This is historical Phase 2 evidence, not proof of Phase 3 acceptance.

## Independently approved Phase 3

Run [51095972324](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51095972324) validated commit `7487a1b5c4f383eb8540a9999722181f83518a6b`. Its original artifact ID was `17564001419` (68,494 bytes, SHA-256 `4a2b8524cd587d4558f5e746d98702ceb04dd453d650871723ed6c0204d7096e`). The original ZIP, outer hash and exact embedded manifest are archived byte-for-byte in Git; all 109 internal checksums were verified against the supplied manifest and original GitHub artifact digest. Verify all three historical archives on every Phase 4 run. This is historical evidence, not proof of Phase 4 acceptance.

### Phase 4 — independently approved

Run 51104677825, candidate 027ee198f74e802859de7a9834ede5fc2ced94e9, artifact 17567402420. The exact original ZIP, outer checksum and all 148 member checksums are permanently archived as `phase4-validated-51104677825.zip`, `.zip.sha256` and `.SHA256SUMS`. Independent audit PASS: 4 allowed and 6 denied connections, 83 exact Hubble records, 203 regression/assertion tests, recovered and healthy GitOps and teardown. DNS was verified functionally rather than via a separate Hubble DNS denial test; workload namespace isolation only.

### Phase 5 — independently approved

[Run 51128620584](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51128620584), commit `f4969e256e74b44febd93b1ebc57d818cec3b602`, artifact 17577711658. Original ZIP independently verified (123,389 bytes, SHA-256 `ca7f628fe2ebecac3c8cdebc40431d7627f7e6df231a053e7c7f5419d97cb2bd`, all 199 member checksums). PASS: 213 tests; 32 actual HTTP 503s fired and cleared the alert; 16/16 reservation responses during Collector outage; fresh traces; 5 allowed/8 denied connections and 106 correlated Hubble records; healthy GitOps and teardown. The original is retained outside Git rather than duplicating it or its manifests here. Phase 5 evidence validates that exact commit, not later Phase 6 commits.
