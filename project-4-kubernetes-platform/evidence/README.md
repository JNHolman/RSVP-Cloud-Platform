# Validation evidence

Each result applies to its exact Git commit. Earlier archives are retained unchanged; every full workflow rechecks the four committed ZIPs, their outer checksums and all embedded member checksums.

## Committed archives

| Run | Commit | Artifact | Files verified |
|---|---|---:|---:|
| [51079804871](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51079804871) | `960e746e234ae6f6faab10eb7b1576742264402c` | 17555528336 | 44 |
| [51083654796](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51083654796) (corrected Phase 2) | `92863a78435161e83dfd6f17b65a396f0e7fbf4e` | 17558340968 | 61 |
| [51095972324](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51095972324) (Phase 3) | `7487a1b5c4f383eb8540a9999722181f83518a6b` | 17564001419 | 109 |
| [51104677825](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51104677825) (Phase 4) | `027ee198f74e802859de7a9834ede5fc2ced94e9` | 17567402420 | 148 |

Each archive consists of the exact original ZIP, its `.zip.sha256` and a byte-identical copy of its embedded `SHA256SUMS` in `.SHA256SUMS`. Phase 2 archives were recovered byte-for-byte by read-only runs [51082532947](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51082532947) and [51085633812](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51085633812).

Phase 4 independent audit: 203 tests, four allowed and six denied connections, 83 correlated Hubble records, healthy GitOps and teardown. DNS was verified functionally, not with a separate Hubble DNS-denial test.

## Independently audited archives retained outside Git

| Run | Commit | Artifact | Files verified | ZIP SHA-256 |
|---|---|---:|---:|---|
| [51128620584](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51128620584) (Phase 5) | `f4969e256e74b44febd93b1ebc57d818cec3b602` | 17577711658 | 199 | `ca7f628fe2ebecac3c8cdebc40431d7627f7e6df231a053e7c7f5419d97cb2bd` |
| [51139193517](https://github.com/JNHolman/RSVP-Cloud-Platform/actions/runs/51139193517) (Phase 6) | `f0e07a98a1fb3ce62d9b86263cfb0d6a17f269a9` | 17583485081 | 201 | `4f3e30fc6967faa88388a8bcefdee463007e362c003cfcba361eff56a940270a` |

Phase 5: 213 tests; 32 actual HTTP 503s triggered the alert, which cleared; 16/16 reservation responses during Collector outage; fresh traces, 106 Hubble records and teardown.

Phase 6: 228 tests, 106 correlated Hubble records for five allowed and eight denied paths, pod replacement 3.34 s, fault detection 4.28 s, Git revert 8.21 s and worker rescheduling 61.50 s. Seven of 19 post-trigger worker-failure probes timed out. Final GitOps was Synced/Healthy, monitoring was restored and all run-scoped resources were removed. Independent audit PASS; no uninterrupted-availability claim.

## Verify an archive

From this directory, run `sha256sum -c <archive>.zip.sha256` (macOS: `shasum -a 256 -c <archive>.zip.sha256`). For an off-repository archive, compare the outer SHA-256 with the table. Extract to an empty directory, then run `sha256sum -c SHA256SUMS` there; the manifest must cover every member other than itself. Compare the embedded manifest with the external copy when provided. Review the recorded run, commit and acceptance evidence before attributing a result to another revision.
