# Contributing

**Status:** current · **Audience:** contributors and reviewers

## How to build and test

All commands run from the repository root:

```bash
./scripts/test_ram.sh       # Wishbone RAM smoke test (Icarus)
./scripts/test_stream.sh    # streaming Laplacian unit test (Icarus)
./scripts/test_webcam.sh    # replay source unit test (Icarus)
./scripts/build.sh synth    # synthesis + reports
./scripts/build.sh impl     # + place, route, bitstream
./scripts/build.sh image <image.png>  # + frame-buffer image -> full rebuild
./scripts/sim_soc.sh        # full SoC simulation (needs synth first)
```

See [Getting started](getting-started.md) and
[Build and revision control](build.md) for details.

## Conventions

- **Documentation:** every design decision and measured result should be recorded
  in the [Design log](design-log.md). New docs pages follow the layout of the
  existing set and carry a **Status** (current / planned / historical) and an
  **Audience** header at the top.
- **Cross-references:** use relative links so the docs work from a clone.
  Mermaid diagrams are preferred over ASCII art.
- **Sources of truth:** design RTL lives in `RevisionControl/Sources/`;
  scripts in `scripts/`; build reports in `build/reports/`.

## Review checklist

Before proposing a change:

- [ ] `./scripts/test_ram.sh` passes.
- [ ] `./scripts/test_stream.sh` passes.
- [ ] `./scripts/test_webcam.sh` passes.
- [ ] `./scripts/build.sh synth` and `impl` complete with 0 errors / 0 critical
      warnings.
- [ ] `./scripts/sim_soc.sh` passes (after `build.sh synth`).
- [ ] New or changed design constants are reflected in the docs
      ([Architecture](architecture.md)) and the design log.
- [ ] The README stays readable for a general audience; engineering detail moves
      into `docs/`.

## Branching

- Migration work happens on `board/zed-microblaze-axi`; `main` is untouched.
- Release notes are added per change set under `docs/release-notes.md`.
