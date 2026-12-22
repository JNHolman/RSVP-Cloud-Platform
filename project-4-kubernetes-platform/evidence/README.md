# Archived Phase 2 evidence

The original validated run [51079804871](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51079804871) tested commit `960e746e234ae6f6faab10eb7b1576742264402c`. Its artifact ID was `17555528336`. The exact original ZIP (34,209 bytes) is preserved here, not reconstructed from individual files. Run [51082532947](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51082532947) recovered it using a read-only Actions token and verified the outer SHA-256 and all 44 inner SHA-256 checksums. The original artifact's expiration no longer affects this archived copy.

From this directory, verify the outer archive using `sha256sum -c phase2-validated-51079804871.zip.sha256` (or `shasum -a 256 -c ...` on macOS). Extract to a fresh directory; verify its embedded `SHA256SUMS` from that directory with `sha256sum -c SHA256SUMS`. The accompanying external manifest is the exact embedded manifest.

This archive is historical evidence for the validated commit only. Subsequent correction runs have their own build/test results and checksums; do not treat old evidence as validation of new commits.
