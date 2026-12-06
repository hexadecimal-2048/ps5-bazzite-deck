# Oberon development baseline

This branch integrates the R62 kernel research into the ordinary PS5 Bazzite
Deck kernel build. It is a source development baseline, not a released or
hardware-qualified kernel.

## Source layout

The existing rmux platform patch and all 28 PS5 patch-series entries remain
unchanged. Eleven additional `ps5-oberon-*.patch` files apply after them.
They contain the incremental changes to 30 kernel files, not a replacement
of the underlying platform patch. The ordinary `build.sh` is the only
kernel build entry point. The original Bazzite image, loader and publication
workflows remain unchanged.

| Patch | Lines |
| --- | ---: |
| `mp1-transport` | 1445 |
| `pm-backend` | 474 |
| `cpu-clock` | 636 |
| `gpu-clock-hwmon` | 872 |
| `gpu-lifecycle` | 437 |
| `gfx-activity` | 217 |
| `sdma` | 664 |
| `hdp-nbio` | 256 |
| `vcn` | 261 |
| `display-lifecycle` | 38 |
| `iommu-observation` | 74 |
| Total | 5,374 |

The previous complete 27,392-line kernel delta is preserved as a reference
in branch `oberon-initial`, commit
`dca2e587c8b03174d492c6030dc783ff2393af2f`. This branch does not carry that
delta, a duplicate builder, a full generated kernel configuration or
historical research archives.

## Reproducibility and validation

- Linux v7.3.7: `c75c928bb4af01748aa107d9fb254e7ac79c49a9`.
- rmux: `8de2aff32314686792fb69b05ff2ebf8c120f67e`.
- PS5 Bazzite Deck parent: `a0b83fb27a553ab6a7f95e9f6cc4d06924fd4957`.
- Image builder: `8a04f659159e794512a8f427f011b5b86fd9b5ed`.
- PS5 IW620 overlay: `6e87c85689a328e79885f31a69e41a1406f8c268`.
- NXP mwifiex: `a5fe4e194bf99315e349d81d77d6dfacec70757a`.

The 28 inherited patch blobs were compared with the pinned repository.
All 26 historical research preimages available in the R44 reconciliation
record match the reconstructed live source. The 30 resulting research
file Git object hashes match the frozen R62 source. Of the remaining 113
files in the old full delta, 91 match inherited postimage indices and
22 were reconstructed and compared byte for byte. Eight further paths
deleted by the inherited display patch are left deleted.

The initial verification manifest records all 143 R62 delta postimages and
those eight inherited absences. This is an optional audit, not a mandatory
constraint on future development.

## Local preparation and build

Use a new build directory; the ordinary build script refuses to overwrite
one. To assemble the source and check the initial baseline without compiling:

```sh
PREPARE_ONLY=1 VERIFY_OBERON_BASELINE=1 REPO="$HOME/ps5-build-oberon-check" bash build.sh
```

Then, to compile/package through the normal builder in another fresh directory:

```sh
VERIFY_OBERON_BASELINE=1 REPO="$HOME/ps5-build-oberon-clean" bash build.sh
```

For later development, omit `VERIFY_OBERON_BASELINE=1` when intentionally
changing the frozen source. The verification script can also be run directly
against a prepared tree. It is not needed for ordinary builds.

The kernel release suffix is `-viva-oberon`, distinguishing this branch from
the live `-viva` kernel and the historical R62 RPM. The normal package and
toolchain pipeline is retained; do not expect the old R62 RPM name or binary
digest. The config is derived from the live config using the normal `cfg`
settings, with IKCONFIG, IOMMU debugfs and AMD uncore diagnostics retained.
RAPL remains disabled as in live: the R62 experiment found no qualified
energy interface and required a runtime blacklist. No new electrical gating,
DMA translation, memory reclamation, CPU boost or boot arguments are enabled.
Existing module parameter defaults and all source attribution are retained.

The original R62 kernel compiled and packaged successfully. This reorganized
series has been reconstructed and checked against source hashes, but the
normal builder and full Git patch application have not yet been executed
end-to-end on a clean host checkout. Perform source preparation and a full
build before any deployment; retain the existing EFI backup and R55 rollback
baseline. No public release, build workflow dispatch or image pin update is
part of this branch.
