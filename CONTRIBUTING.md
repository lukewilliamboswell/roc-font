# Contributing to roc-font

Use issues for bugs and design discussion, and pull requests for changes.
Say what behaviour changes, why, and how you checked it. Report a suspected
vulnerability privately, as [SECURITY.md](SECURITY.md) describes.

Read [AGENTS.md](AGENTS.md) before your first change. It explains the
package boundary, how to handle untrusted font bytes and which checks
to run for each kind of change.

## What you need

Put the latest [Roc nightly](https://github.com/roc-lang/nightlies/releases)
first on `PATH`. Install [Blueprint 0.15.0](https://github.com/lukewilliamboswell/roc-blueprint/releases/tag/0.15.0),
Python 3.10 or later, Git and the usual Unix archive tools (`tar`, `zip`,
`unzip`). Bundle inspection needs `zstd` with Python versions before 3.14.
Blueprint runs without Nix on x86-64 Linux, ARM64 Linux and Apple Silicon macOS.

Blueprint supplies Roc 0.1.0 as `roc-stable` for the scripts. The package
and its consumers use the nightly on `PATH`. Leave `ROC` unset when running
Blueprint. To format automation, run `blueprint run format-scripts`.
Use bare `roc fmt` for package and consumer files.

The recipes in [Blueprint.roc](Blueprint.roc) pin the script compiler,
roc-policy, release-package and roc-docs. After changing a recipe, run
`blueprint update` and compare the URLs, sizes and SHA-256 digests in
`blueprint lock show --json` against the releases for all three systems.
Commit the reviewed lock with the recipe. Keep each script's `roc:` header
in step with `roc-stable`. Blueprint fetches basic-cli, roc-star and their
dependencies from the content-addressed URLs in `RocPackages`.

CI and cached conformance need no oracle libraries. For the local allocation
checks, put `tools/oracle/.venv/bin` first on `PATH` after the setup in
[the conformance guide](docs/conformance.adoc). The benchmark harness uses
the pinned fontTools and uharfbuzz versions to generate test fonts.

## Run the checks

Run the same smoke check as CI from the checkout root.

```sh
blueprint check
blueprint run check -- --smoke
```

The script reports both compilers, checks script pins and formatting, and
runs the package and consumer checks. It tests the release-note renderer,
replays recorded conformance cases, checks the public API documentation
and bundle contents, and runs `git diff --check`.

Use `blueprint run check` for the full local run, including allocation and
growth checks. Select or skip steps with the following commands.

```sh
blueprint run check -- --list
blueprint run check -- --only fmt,check,test
blueprint run check -- --skip fuzz-smoke
```

### Test what you fly

The checks test the bundle users import, never the source tree. Before
the steps, `scripts/check.roc` runs `roc bundle package/main.roc` once,
serves the bundle from a loopback address (`scripts/flight.py`) and
compiles every consumer of the package (the API tests in `tests/api/`, the
fuzz targets, the conformance driver, the benchmark programs and the
examples) with `--replace-dep ./package/main.roc <url>`. Those steps run in
a hard-linked mirror of the checkout under `.roc-font-tmp/checks/run-*/mirror`
whose `package/main.roc` is a sentinel that does not compile, so a step
that compiled the sources fails. The package's own top-level `expect`s,
run by `roc test package/main.roc`, are the only source-level tests.

`scripts/run_fuzz.py`, `conformance.py`, `bench.py` and `scripts/examples.roc`
also serve a fresh bundle when run on their own. For quick local iteration
each takes `--source` (as does `scripts/check.roc`) to compile `package/`
directly; never use it to decide that a change is ready. To run any other
command against a served bundle:

```sh
python3 -I scripts/flight.py -- sh -c \
  'python3 scripts/roc_consumer.py roc test --opt=dev --replace-dep ./package/main.roc "$ROC_FONT_BUNDLE_URL" tests/api/main.roc'
```

`blueprint run check -- --bundle FILE` serves a given
bundle instead. The release workflow uses this option to test the exact
asset it publishes. Consumer commands use `scripts/roc_consumer.py` to keep
basic-cli 0.28.1's `Path.roc` warning visible. The adapter accepts only that
single known warning on an otherwise successful consumer check, build or
test. Package and script checks use their compilers directly.

Use these Blueprint tasks for individual checks.

| Task | What it runs |
| --- | --- |
| `test` | the compiler report and the tests on the dev backend |
| `fuzz-smoke` | `scripts/run_fuzz.py smoke`: build each fuzz target and replay its seeds |
| `spec-smoke` | run the optimised roc-star specification suite |
| `conformance` | `scripts/conformance.py`: compare with the recorded oracle results |
| `bench-quick` | `scripts/bench.py --quick`: a timing smoke run against the comparison programs present |
| `docs` | render the manual in `docs/` into `.docs-out/` |
| `examples` | build and run every example in `examples/` against its recorded output (`-- --update` re-records) |

On pull requests, `--smoke` runs every registered fuzz target for 200
inputs and runs one Roc-only benchmark pass. The allocation ratchet, the comparison
programs and fuzz campaigns run locally. Before pushing a change to a hot
path or a reading or shaping stage, run `blueprint run check` and
`python3 scripts/run_fuzz.py campaign`.

CI keeps the `roc-star-evidence` artifact for seven days, including on
failure. It contains the reports under `.roc-font-tmp/fuzz/runs/`, including
the spec suite's SQLite database, and any saved inputs under
`.roc-font-tmp/fuzz/crashes/`. The mirror shares these directories with
the checkout through `ROC_FONT_TMPDIR`.

### The compiler moves

If a new nightly breaks a pull request, compare the failure with the
latest scheduled run of `ci.yml` on `main`. That job runs the same product
checks every day. Fix a compiler-caused break in its own pull request.

Published final releases are covered by `.github/workflows/nightly.yml`,
roc-automation's shared nightly compatibility check: every day it builds
and runs the latest final release's examples archive, unchanged, with the
latest nightly, and keeps one tracking issue open while that fails. It
skips release candidates. A failure there calls for a patch release.

Release CI requires the latest nightly and the latest stable Roc release.
The build records its nightly in the release notes. After testing on that
nightly, the required **Test release candidate** job resolves the latest
final version from `roc-lang/roc` and runs the tests and examples against
the same bundle. Pull requests run this check too. The stable release
follows upstream independently of the compiler pinned for scripts.

The hosted checks reuse the selected compiler archive by SHA-256 and verify
the restored bytes. Blueprint separately verifies cached artifacts for each
job's locked tool set before running its tasks.

The release workflow compares the public API with the latest final release.
For a release candidate it checks the intended final version with
`roc bump --expect`. If the latest nightly cannot compile an older published
bundle, lock a compatible compiler for that release pair alone. Keep building
and testing the candidate on the latest nightly. The November 7 nightly was
needed for [0.1.1 to 0.1.2](docs/releases/0.1.2.adoc). That comparison ended
when 0.1.2 shipped.

## Where things live

| Path | Contents |
| --- | --- |
| `package/` | the package; `package/main.roc` is what ships; each module's top-level `expect`s test internals the public API cannot observe |
| `tests/api/` | tests of the public API, run against the served bundle as a consumer imports it |
| `tests/support/` | test-only font builders, never reached from `package/main.roc` |
| `tests/fonts/`, `tests/cases/` | test fonts with their licences, conformance cases and fixtures |
| `tests/oracle/records/` | recorded reference results that `roc test` and the review replay |
| `fuzz/` | roc-star fuzz and model targets, seeds and dictionaries |
| `bench/` | benchmarks, roc-star workloads, the allocation baseline and comparison programs |
| `tools/` | the conformance driver, oracle tooling and default-font pins |
| `scripts/` | the check, fuzz, benchmark and conformance entry points |
| `docs/` | the manual |

Test modules and test fonts never enter the package's import graph, so
`roc bundle` leaves them out.

## Deeper guides

Each kind of test has a chapter in the manual:

- [docs/conformance.adoc](docs/conformance.adoc): cases, the driver,
  recording oracle results, gating and known failures.
- [docs/fuzzing.adoc](docs/fuzzing.adoc): each target's contract, running
  longer, and turning a crash into a permanent `## fuzz regression:` expect.
- [docs/benchmarks.adoc](docs/benchmarks.adoc): the timing comparison and
  the allocation ratchet, and when to update the baseline.
- [docs/default-fonts.adoc](docs/default-fonts.adoc): the shipped fonts,
  their licences, provenance and how to verify them.
- [docs/variable-fonts.adoc](docs/variable-fonts.adoc): variable-font
  scope, numerics and testing plan.
- [docs/architecture.adoc](docs/architecture.adoc): the design and the
  reasons behind it, cited as "architecture §N".

## Documentation

`roc docs package/main.roc` is the API reference and the authority for
public names; the checks fail when it shows an internal helper. The manual
is AsciiDoc under `docs/`, with `docs/index.adoc` as its entry point; render
it with `blueprint run docs`. It is built by roc-automation's shared
renderer, which accepts a subset of AsciiDoc and rejects the rest: link
between chapters with `xref:chapter.adoc#section-id[text]`, give tables a
header row and explicit `cols`, and avoid escaped `\|` separators in cells.

## Prepare a release

Write `docs/releases/<version>.adoc` for someone deciding whether to
upgrade. Start with `= roc-font <version>`, include `{package-url}` in the
example dependency, and include the file from `docs/releases.adoc`.
A pull request renders the highest numbered notes with the locked
`release-package render-notes` command. The workflow adds the tested compiler.

The shared `release-package build` command in tools-0.14.0 expects only files
directly under `package/`. Our bundle also carries the fonts and licences
in `package/fonts/`. The release workflow runs `roc bundle`, verifies the
font inventory against its pins and packages the examples with
`scripts/release_examples.roc`. The test job checks the transferred bundle
in the consumer mirror, then runs `release-package test-archive` with an
empty cache and the unchanged examples ZIP.

After the dry run passes and the notes reach `main`, dispatch **Release**
from `main` with an unused version such as `0.3.0-rc1`. Only the protected
publish job can attest and publish the tested assets.

## When a new nightly changes results

A new nightly can change formatting and allocation counts. Format the
package and consumer files with that nightly. If the allocation check
reports `compiler-changed`, reproduce the change on unmodified `main`
before updating the baseline. In the pinned oracle Python environment,
run `python3 scripts/bench.py --check --update-baseline`, review the
diff and explain it in a separate change.
