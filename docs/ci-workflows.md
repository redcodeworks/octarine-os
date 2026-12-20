# CI workflows (`.github/`)

Everything that builds, tests, signs and publishes the images runs from here.

- `workflows/` has the GitHub Actions workflows. `test.yml` runs the fast sanity check and the behavior tests (one job per test group, `image` and `recipes`) and the workflow security audit (`zizmor`, also weekly) on every branch; `build.yml` builds the default
  image on `testing` and `main` and every day; the prebuilt programs (scx, extest, Ghostty) are built by the separate octarine-bins repository, and this image installs the octarine-bins image at its floating `latest` tag (each run resolves it to a digest and verifies its signature first); `publish-latest.yml` moves the
  `latest` tag; `bump-pins.yml` opens one independent pull request per pinned version that moved (only chunkah is pinned now; one commit each, cut from `testing`, so any subset can be merged in any order and a pin you do not want is just closed; a newer bump of the same pin replaces its older pull request; rerun by hand with `gh workflow run bump-pins.yml --ref testing`, add `-f dry_run=true` to only print what it would open); the rest are maintenance (old daily image cleanup, a rollback).
- `promote-to-main.yml` is run by hand after bumping pins: it opens (or, when one is already open, updates) the single pull request from `testing` into `main`, listing the commits and the state of the checks `main` requires. It never merges anything; you review and merge. Start it from the Actions tab (once the file is on `main`) or with `gh workflow run promote-to-main.yml --ref testing`; add `-f dry_run=true` to only print what it would write, or `-f title="..."` to choose the title (140 characters at most).
- `scripts/` has the shell and Python helpers the workflows call (planning which builds are needed, registry and signature
  checks, smoke tests, pin bumps). `actions/` has two small shared steps (tool install, and signing of the variant images).
- `dependabot.yml` configures dependency updates; `zizmor.yml` holds the ignores of the workflow audit (the `zizmor` job of `test.yml`).

How a change flows: work on a feature branch, where `test.yml` runs a fast sanity check (the required `test`, only the obvious: shell syntax and workflow files that parse) and the behavior tests (`suite`, not required, cancelable); open a pull request into `testing`; merging
it makes `build.yml` build and publish the `testing` image (a newer merge cancels an older build: the per-commit tags are pushed, signed and verified first, and `testing` moves to the signed digest only after that, so a cancel leaves the previous signed image in place). A pull request from `testing` into `main` (the only way into
`main`, enforced by `require-testing-branch.yml` and the branch rules) is checked, and merging it promotes the tested
build instead of building again; each image then moves its own `latest` tag, independently of the others. Pushes that change
only documentation skip the image builds.

Before editing: workflows are audited for security problems, and the required checks (`test`, `secrets` and the build
check) must keep their names. Scripts are tested from `tests/<group>/` (`pipeline`, `supply`, `image`, `recipes`; a new test goes into one of those directories and needs no workflow change), so a change to a script usually needs a test change too.

Images built by the scheduled daily build also carry a tag `daily-YYYYMMDD` (the default image). `prune-daily.yml` runs
weekly and keeps the newest 14 of those, deleting older daily images and their signatures; the image behind `latest`, `testing`
builds and everything else are never deleted. See what it would do with `gh workflow run prune-daily.yml -f dry_run=true`. Testing
images accumulate (public registry storage is free); delete old package versions by hand in the GitHub packages UI if ever needed.

## What the build depends on, and how each part is held

The rule: the base image, the Homebrew files image, the octarine-bins image and the Fedora packages float (each run resolves the three images to a digest once and verifies its signature, and fails closed); other tools from another repository are pinned by digest and move only through a bump pull request (the weekly pin bump, approved by the owner).

| Dependency | Treatment |
|---|---|
| Base image `silverblue-main` | floats at the tag; resolved to a digest and signature-checked on every build |
| Fedora packages, negativo17 multimedia packages | float (installed from the live repositories); a COPR or vendor repository would be pinned and optional only (none today) |
| `octarine-bins` (prebuilt scx, extest, Ghostty; the owner's octarine-bins repository) | floats at `latest`; resolved to a digest and verified with its own key at the start of every run |
| Homebrew files image | floats at `latest`; resolved to a digest and signature-checked at the start of every run |
| chunkah | pinned by digest, moved by the bump pull request (`just bump-pins`, run by hand) |
| GitHub Actions | pinned by commit, moved by Dependabot pull requests |
| CI tool versions, the runner label, the vendored public keys | changed by hand |
