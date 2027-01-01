# CLAUDE.md

Project guidance for Claude Code. This file is the project's memory of what is true now: durable rules and decisions, not history. It is
public, so never put secrets, hostnames or personal data in it. The dated reasoning behind older decisions (and everything about the variant
images that existed until 2026-12-20) is in `docs/archive/CLAUDE-md-2026-12-20.md`: `grep -n` it before re-deriving a rule; the pointers
below name its sections.

## What this is

A personal, publicly shared bootc image, ONE image (`ghcr.io/redcodeworks/octarine-os`, since 2026-12-20: the dx, gx, NVIDIA, NVIDIA-dx,
NVIDIA-gx and dx-gx variants are gone), built on `ghcr.io/ublue-os/silverblue-main:45`, which has been Fedora Remix since 2026-12-15
(`ID=fedora-remix`, `ID_LIKE=fedora`; ublue-os/main #3187). It makes one AMD desktop reproducible. `README.md` is the user-facing description,
`docs/CONFIG-GUIDE.md` the two-step setup guide, `docs/README.md` indexes the other documents. The image carries gcc, gcc-c++, make and
binutils (and nothing else of a toolchain), a VM-hosting set (optional package list), niri and Noctalia next to GNOME, Cockpit, backup tools
and hardening defaults. Steam runs in a distrobox, not on the host.

## README policy

User-facing, concise: what, why, basic use. No notes to yourself, no implementation details (those go here). Sections: Build status (one
badge row, main and testing), Requirements, Highlights, Install (with the Recipes list: every `ujust` recipe, one line each, no step lists),
then Contributing, License, Credits, and last "About this repo" (personal project assisted by Claude, tested only on the owner's setup, not
maintained beyond the owner's needs, forks encouraged; its `### Fork it` heading is linked from `AGENTS.md`). No design rationale, process
history, CI or branching internals. American English. No test reads the README.

## Layout

- `Containerfile`: stages `brew` (the ublue brew files image) and `binaries` (the octarine-bins image), both FROM `<image>:latest${PIN:+@}${PIN}`, `ctx` (build scripts, package
  lists, system_files, cosign.pub), then `FROM ${BASE_IMAGE}:${FEDORA_VERSION}${BASE_PIN:+@}${BASE_PIN}`, one `RUN` of `build.sh`, and
  `bootc container lint --fatal-warnings`. ARGs sit before the first FROM.
- `build_files/`: `build.sh` (orchestrator, Bluefin's shape; every file derived from a Bluefin file has a header saying so) and its numbered
  steps `00` image info, `01` signature policy, `04` packages, `05` kernel-devel removal, `06` SELinux module, `07` branding, `10` binaries,
  `17` services, `18` workarounds, `19` initramfs, `21` image identity, then `validate-repos.sh`, `final-cleanup.sh`.
  Helpers: `install-packages.sh`, `install-binaries.sh`, `gen-schedulers.sh`.
- `system_files/`: copied onto `/` (PAM, sysctl, firewalld, sudoers, dconf, Flatpak preinstall lists, niri configs, `ujust` recipes under
  `usr/share/ublue-os/just/`, helpers under `usr/share/octarine-os/`, units, the Cockpit Quadlet, the SELinux module source).
- `packages/default/`: `required-fedora.txt` (one strict dnf5 transaction) and `optional-fedora.txt` / `optional-negativo17.txt` (best effort). The host gaming tools `gamescope`, `mangohud` and `gamemode` are in
  `optional-fedora.txt` (added 2026-12-20, Kevin: Steam is the Flatpak, no 32-bit or host Steam stack; optional so one broken dependency cannot stop the
  build, the smoke test warns for each miss). The package's `/usr/share/gamemode/gamemode.ini` is shadowed by the image's `/etc/gamemode.ini`.
- `config/image.env` (name, labels) and `chunkah.env` (rechunk pin); `keys/` (vendored public keys, `docs/signing-keys.md`); `Justfile` (build
  and release recipes, not in the image; `just check` = `just --fmt --check`); `githooks/` (opt-in `just install-hooks`: gitleaks pre-push,
  `ruff format` and `shfmt` pre-commit when installed).
- `.github/workflows/`: `test.yml`, `build.yml`, `publish-latest.yml` (reusable, called by `build.yml`), `bump-pins.yml`,
  `promote-to-main.yml`, `require-testing-branch.yml`, and the manual `rollback-latest.yml` and `prune-daily.yml` (keep them as they are). CI scripts are Python under
  `.github/scripts/<NN-stage>/` (uv-locked, `uv run --frozen --no-dev python -I ...`, tested by `tests/py`); the smoke tests
  (`60-smoke/default-smoke.sh`, `compiler-smoke.sh`) stay shell because they run inside the image. `.archive/shell-ci` keeps the old shell CI.
- `tests/`: `tests/image/*.sh` and `tests/recipes/*.sh` (stub-based behavior tests, run by `test.yml` in plain Fedora 45 containers) and
  `tests/py` (pytest). `docs/`: documents; `docs/archive/` history.

## Base image and Fedora upgrades

- The base is `${BASE_IMAGE}:${FEDORA_VERSION}`. The defaults are in `build.yml`'s `env:` block (repository variables `BASE_IMAGE`,
  `FEDORA_VERSION` override them) and repeated as ARG defaults in the Containerfile (keep both in sync).
- The base floats (Kevin wants daily base fixes), but each run resolves it ONCE to a digest (`10-plan/base_pin.py`), verifies its cosign
  signature with `keys/ublue-os-main-cosign.pub` (fails closed, a rotated key is named as a cause) and builds FROM that digest. Labels record
  `org.octarineos.upstream-base` and the base index digest.
- A base change is a risk: it can change os-release, extensions, repositories, packages. That is why the smoke test and `validate-repos.sh`
  have a fatal and a warning tier (below). The daily build on `main` builds the live base and smoke-tests it before it pushes `latest`; there is
  no earlier canary on `testing` (a possible later change, not decided).
- Fedora major upgrade: `gh variable set FEDORA_VERSION --body 46 -R redcodeworks/octarine-os`, build on `testing` (a variable change starts no
  build), `bootc switch` to the `testing` tag, keep a deployment pinned, then promote. To try the next Fedora without publishing: set the
  variable, `gh workflow run build.yml --ref <a branch other than main or testing>` (validation build, nothing pushed or signed), then
  `gh variable delete FEDORA_VERSION` (the variable is read by every run, the daily one included). Details: archive "Base image and Fedora
  major upgrade", "Testing the next Fedora".

## The build

- **Order and traps.** `build.sh` prints one `::group::` per step and has an EXIT trap that closes the group and prints `::error::`. It
  refuses to build when `system_files` holds key material (`u2f_keys`, private keys, `.env`), keeps the base `00-default`, `10-update` and
  `30-distrobox` just files as `*-base.just` (ours import them; a missing one fails the build, the signal that the base changed), copies
  `system_files` (which overwrites the base's `15-luks`, `40-nvidia` and `50-akmods` just files with our empty stubs: they hide the base's
  `toggle-nvk`, `setup-luks-tpm-unlock` and `configure-broadcom-wl` recipes, and the base justfile imports them by name, so they stay),
  appends an `import?` of `75-octarine-virthost.just` to `/usr/share/ublue-os/justfile`, fixes the sudoers mode, runs `dconf update`.
- **Signature policy** (`01`): derived from `IMAGE_ORG`, `IMAGE_NAME` and `cosign.pub`: the key in `/etc/pki/containers`, a `registries.d`
  entry and a `sigstoreSigned` rule for `ghcr.io/<org>/octarine-os` only (the rules of the removed variants were dropped on 2026-12-20; a
  machine on an old image keeps its own policy). Install flow: `bootc switch`, then `bootc switch --enforce-container-sigpolicy`.
- **Packages** (`04`): `install-packages.sh packages/default`: `required-*.txt` strict (a missing name fails the build, so a release
  difference stops it), `optional-*.txt` best effort (retried, then per package; what failed is printed as `OPTIONAL PACKAGE MISSING` and
  written to `/usr/share/octarine-os/optional-packages-missing`; the smoke test reports it). Syntax: one token per line, `name`, `name.arch`,
  `@group`, `a|b` alternatives. Removed from the base: firefox (+langpacks), gnome-software, toolbox. Standing policy: required packages are
  Fedora's own (vendor "Fedora Project"); anything else goes to an optional list. Compilers: gcc, gcc-c++, make, binutils (221 MiB). No wine
  (dropped 2026-12-20). The VM-hosting set is a section of `optional-fedora.txt` (libvirt, qemu-kvm, virt-install, virt-manager, virt-viewer,
  virtiofsd, swtpm, swtpm-tools, dnsmasq, edk2-ovmf, libvirt-nss, cockpit-machines); `ujust virthost-setup` configures it.
- **Repositories** (`validate-repos.sh`, after the last install): the six ids the base enables (`fedora`, `updates`, `updates-archive`,
  `fedora-cisco-openh264`, `fedora-multimedia` (negativo17; enabled by an override file, the `.repo` says 0) and the ublue akmods COPR) are
  expected silently. Any other `fedora*`/`updates*` or `copr:...:ublue-os:*` id only WARNS (`::warning::`); every other id (RPM Fusion,
  another COPR, a vendor repository) fails the build. No RPM Fusion is in the base. The exact-match history: archive "Image build steps added
  2026-11-14".
- **SELinux** (`06`): `semodule -i octarine-local.cil` after every package step (narrow rules, reasons in the file; remove a rule when
  its upstream fix is in the image). Rules 4-11 are `filecon` rules giving `snapperd_data_t` to `<dir>/.snapshots` for `/opt`, `/srv`, `/root`, `/usr/local` and
  their `/var` targets (2026-12-20): confined `snapperd` creates snapshot directories only under that type and resets the label of `.snapshots` to the
  policy default first, so `chcon` is futile. The image ships no snapper configs and enables no snapper timer (the configs live in the owner's `/etc`).
  Check with `matchpathcon /opt/.snapshots` (the build log and a smoke warning do it); whether CIL `filecon` reaches `file_contexts` is not proven offline.
- **Binaries** (`10`): see "Prebuilt binaries". **Services** (`17`): only brew units, `octarine-keep-deployments.service`, global
  `podman.socket`, pcp units when pcp is installed; `sshd`, `tailscaled`, `cockpit.service`, snapper timers stay off.
- **gamescope capability** (`11-gamescope-caps.sh`, after the binaries step, 2026-12-20, Kevin): when the optional package `gamescope` is installed, `setcap
  cap_sys_nice+ep /usr/bin/gamescope` and a `getcap` check; a failure of either FAILS the build (hooks `GAMESCOPE_BIN`,
  `GAMESCOPE_SETCAP`, `GAMESCOPE_GETCAP`, test `tests/image/gamescope-caps.sh`); a smoke `warn` checks it. It applies to the HOST gamescope only: the
  Flatpak gamescope extension runs in a sandbox that cannot use file capabilities. AT_SECURE caveat: a binary with file capabilities makes the loader
  strip `LD_PRELOAD` and similar variables from ITS OWN environment, so anything that relies on `LD_PRELOAD` set in the environment before the host
  gamescope starts is lost for gamescope and its children. A preload passed as a `flatpak run --env=` argument is not affected. Checked 2026-12-20: no
  recipe, desktop file or snippet in this repository starts the host gamescope with `LD_PRELOAD` in its environment (`ujust gaming-setup`'s launcher runs
  `flatpak run --command=gamescope` with `--env=LD_PRELOAD`, i.e. the Flatpak one).
- **Initramfs and identity** (`19`, `21`): dracut runs with `--add ostree`, the plymouth watermark must be in the initramfs; `IMAGE_ID`,
  `IMAGE_VERSION` and `PRETTY_NAME` (`octarineOS (<version>)`, shown in the boot menu) are written AFTER dracut (dracut copies os-release into
  the initramfs). The version is `<YYYYMMDD>-<short sha>`, channel-neutral, also the OCI version label.
- **Last**: `final-cleanup.sh` leaves nothing that `bootc container lint --fatal-warnings` objects to; there is no `20-tests.sh` any more (removed 2026-12-20: a fatal path outside the
  smoke tiers; its protections are smoke warns).
- Size guard: an image over 15 GiB fails. Disk: the `Check disk space` step runs the cleanup action only below 60 GiB free.

## Prebuilt binaries (octarine-bins)

The scx schedulers, the extest libraries and Ghostty are built, signed and promoted by the separate repository `redcodeworks/octarine-bins`
(Kevin tried building it in this repository on 2026-12-20 and went back to the separate repository the same day; the design is in git history, branch `feat/bins-pin-switch`). `ARG BINS_IMAGE` (default
`ghcr.io/redcodeworks/octarine-bins:latest`) and `ARG BINS_PIN` in the Containerfile: the image FLOATS at `latest` (see "Floating upstream
images" below). `install-binaries.sh` bind-mounts the image at `/binaries`, installs the listed components, checks that every ELF resolves its
libraries in THIS image (`ldd`; 32-bit extest needs only libc-level libraries) and records licenses and sources under
`/usr/share/licenses/octarine-binaries/`. `gen-schedulers.sh` generates the scheduler registry, `scx@` units and polkit rule from the manifest;
nothing is enabled (preset says disable). Components (scx, extest, ghostty): a KNOWN one (an `install_<name>` function) is strict (the `required` list scx, extest, ghostty must be present, a broken one fails the build); an UNKNOWN one in `/binaries/COMPONENTS` is skipped, not installed, not ldd-checked, logged with a `::warning::`, recorded in `/usr/share/octarine-os/binaries-skipped` and warned about by the smoke test (since 2026-12-20, because the image floats on `latest`: a new component may be PUBLISHED before it is read here, but needs its reader here before it is INSTALLED); a component name outside letters, digits, dash and underscore fails the build. The layout of known components is unchanged. **Sunshine** (Kevin, 2026-12-20: "remove the native sunshine build from the image"): the image installs NO native Sunshine; he runs the Flathub Flatpak `dev.lizardbyte.app.Sunshine`. `install_sunshine`, its `setcap`, the `miniupnpc` package and the smoke checks are gone; a `sunshine` component that octarine-bins still ships is SKIPPED like any unknown component (logged, listed in `binaries-skipped`; the smoke warn ignores that one name; `tests/image/install-binaries.sh` covers it). What stays for the Flatpak: the firewalld service `sunshine` (named by the zone, same ports), and OUR OWN `usr/lib/udev/rules.d/60-octarine-streaming-input.rules` (uinput and uhid access, virtual gamepads; adapted from Sunshine's rules, GPL-3.0, credited in the file) and `usr/lib/modules-load.d/60-octarine-streaming-input.conf` (`uhid`), checked by one smoke warn. Tests: `tests/image/install-binaries.sh`,
`schedulers.sh`. `ujust scheduler` picks a scheduler at boot and for GameMode time; helper scripts are in `/usr/libexec/octarine-os/`
(`scx-*`, `gamemode-start/end`). Details and the trust notes for the polkit rule: archive "Prebuilt binaries", "sched_ext schedulers".

## Homebrew, floating upstream images and pin bumps

- Homebrew comes as files from `ghcr.io/ublue-os/brew` (`ARG BREW_IMAGE`, default `:latest`, `ARG BREW_PIN`). First-boot extraction and the
  6-hourly `brew update` are on; the 8-hourly `brew upgrade` timer is off (our preset wins). `/etc/profile.d/brew.sh` appends brew to the END
  of PATH.
- **Floating upstream images (Kevin, 2026-12-20).** The brew image and the octarine-bins image float at `latest`, like the base. Accepted
  trade-off (Kevin's decision): these two images have no PR-reviewed pin any more; one run still uses ONE signature-verified digest; a signed
  upstream push reaches the next build; the same repository commit can build a different image on another day (already true for the base).
  How: the `plan` job of `build.yml` runs `10-plan/upstream_pin.py` once per image (resolves the tag to the sha256 of `skopeo inspect --raw`,
  verifies the signature of that digest, or of its linux/amd64 child for a manifest list, with `keys/ublue-os-brew-cosign.pub` or
  `keys/octarine-bins.pub`, FAILS CLOSED on any resolve or verify error) and passes `brew_pin` and `bins_pin` to `build_push`, which builds
  FROM those digests (`BREW_PIN`, `BINS_PIN` build args; `base_pin.py` is a thin caller of the same code) and `just build` records them in the
  labels `org.octarineos.upstream-brew` and `-bins` (plus a `-verified` label each). A local `just build` leaves the pins empty and builds on
  `:latest`. Nothing in the repository changes when an upstream image moves, so the input hash cannot see it: the scheduled skip
  (`plan_skip.py`: `BREW_NOW`/`BINS_NOW` against the labels of `latest`) builds when either digest moved or a label is missing, and the testing
  reuse (`plan_vanilla_reuse.py`) reuses an older image only when its two labels equal this run's digests (an image from before the labels is
  never reused: one build records them). `plan_promote.py` does not compare them: promoting retags the tested image as it is. The plan job
  resolves the images on every run that may build (also promotions); a failure there fails the plan.
- `bump-pins.yml` (MANUAL since 2026-12-20, Kevin: no schedule; run `just bump-pins` or `just bump-pins true` for a dry run, which dispatches it on `testing`): one job and one independent pull request per pin cut from `testing`; the only
  pin left is chunkah (the brew and bins kinds and the `just brew-bump`/`just bins-bump` recipes were removed 2026-12-20). Actions are bumped by
  Dependabot (weekly, into `testing`, 7-day cooldown). Tool versions (cosign, just, gitleaks, zizmor), the runner label and keys change by hand.
  Details: archive "Pin bumps".
- **Promote to main** (`promote-to-main.yml`, manual `workflow_dispatch` only, input `title`, `dry_run`; run it after the pin-bump PRs (chunkah) and any
  other changes are merged into `testing`): the Python script `.github/scripts/90-promote/promote_pr.py` reads the state from the API and AMENDS the one open `testing` ->
  `main` PR, CREATES one when none is open, does nothing when `main..testing` is empty and refuses (exit 1) when more than one is open or (exit
  2) when the title is over 140 characters. The body lists the commits and a table of the required checks read from the testing tip. It never
  merges. Because a PR written with `GITHUB_TOKEN` starts no workflow, the script posts the check run `require-testing-branch` itself
  (`checks: write`) after verifying the guard's condition (head `testing`, same repository, base `main`); the real guard workflow is untouched.
  The other two required checks are commit checks of the testing tip, which is the PR's head, so they are already attached. Run:
  `gh workflow run promote-to-main.yml --ref testing [-f title=...] [-f dry_run=true]` or the Actions tab; the Actions tab lists it only once
  the file is on `main` (it arrives with its own first promotion). Pipeline-only in `inputs_hash.py`.

## Branching and CI

- **GitLab Flow.** Feature branch (`feat/`, `fix/`, `hotfix/`) -> pull request into `testing` (squash) -> pull request `testing` -> `main` (merge
  commit; `require-testing-branch.yml` rejects any other source). Direct pushes to both are blocked, no bypass. Rulesets: into `testing` the
  checks `test` and `secrets`; into `main` `Build and push image`, `require-testing-branch` and `Sign and verify images`. NOTE (2026-12-20):
  the main ruleset used to require `Build dx and push image` and `Build gx and push image`; those checks no longer exist, so the ruleset must
  not name them or no promotion can merge (the hub applies rulesets). Agents may merge their own feature pull request into `testing` only when
  they are the merge owner the hub named; merging into `main` is the owner's.
- **No builds on dev branches.** `build.yml` has no `pull_request` trigger; a feature branch gets only `test.yml` (jobs `test`,
  `suite (<group>)` (a static matrix of `image` and `recipes`; `sanity.py` fails when a `tests/<dir>` with shell suites is not in it), `secrets`, `zizmor`). The image is built when the change lands on `testing` (push) and on `main` (promotion), on the
  daily schedule (11:17 UTC, off the hour) and by manual dispatch. A dispatch from any other branch builds as validation only (nothing
  pushed or signed). A red build is fixed forward with a new branch.
- **`build.yml` jobs.** `plan` (decides build, promote or nothing; docs-only pushes build nothing; a scheduled run skips while the base, brew and bins digests,
  repository content and `latest` are unchanged and `latest` is younger than 7 days), `build_push` (base pin, `just build`, size guard, smoke
  test, compiler smoke test, scx kernel check, rechunk with chunkah, Secure Boot check of the kernel with Universal Blue's key, push), `promote`
  (on `main`: retag the signed `testing` digest when the input hashes are equal), `sign` (environment `signing`, cosign key
  `SIGNING_SECRET`, verifies every tag), `build_result` (required check `Build and push image`), `publish` (calls `publish-latest.yml`, moves
  `latest` only after the signature was checked; `publish-latest.yml` takes only `digest` and `dry_run` (called) or `tag`, `reason`, `dry_run` (by hand), and `rollback-latest.yml` only `tag`, `reason`, `dry_run`: the `image` input and the dx/gx name table were removed 2026-12-20), `alert` (one issue `ci-failure-default` per streak of failures on `main`).
- **Tags.** `testing` pushes publish immutable `testing-<sha>`/`testing-<date>-<sha>` first; the moving `testing` tags move only after the
  digest is signed and verified. `main` publishes dated tags, then `publish-latest.yml` moves `latest`. Scheduled builds add `daily-YYYYMMDD`
  (`prune-daily.yml` keeps 14; its plan is `50-bump/prune_plan.py`, ONE package, octarine-os, and a failed `latest` lookup stops the run). Concurrency: a newer push to `testing` cancels the older run; `main` runs queue and never cancel.
- **Input hash** (`10-plan/inputs_hash.py vanilla`): hash of every tracked file that is neither docs-only (`docs_only.py`: top-level `*.md`,
  `docs/**`, `tests/**`, LICENSE) nor pipeline-only. It is the label `io.github.redcodeworks.octarine-os.vanilla-inputs` (the name stayed from
  the variant era); `plan_vanilla_reuse.py`, `plan_promote.py` and the scheduled skip compare it (the floating brew and bins digests are compared separately, see "Homebrew, floating upstream images").
- **Hub watch.** Project agents end their turn at the push; the hub's `ci-watch` reports each push. Failure alerts and rollback: archive
  "Failure alerts", "Publishing latest".

## Tests

- **Fast lane** (`test.yml`): `test` (`70-check/sanity.py`: `bash -n`, Python compile, workflow parse; plus `just check`) and `secrets`
  (gitleaks) are the required checks, the behavior suite is not. Run locally: `just check; for t in tests/image/*.sh tests/recipes/*.sh;
  do bash "$t" || echo FAIL $t; done` and `uv run --frozen --no-dev --with pytest python -I -m pytest tests/py`. No local image build, no
  local full CI: GitHub CI on the pull request is the test.
- **What tests may assert** (Kevin, 2026-11-16): syntax, parse, cheap obvious checks, and stub-based behavior of logic that first runs on
  `main`, schedule or publish. NOT workflow YAML text, README or doc prose, comments, exact messages, file lists, version or digest
  literals. When such an assertion fails, delete or loosen it. Interactive recipes get a thin smoke only. Keep tests fast (`RETRY_DELAY=0`,
  no sleeps).
- **Smoke test tiers** (`60-smoke/default-smoke.sh`, run inside the built image; tightened 2026-12-20, Kevin: "most smoke tests warnings only").
  `check "<desc>" "<one quoted command string>"` is FATAL, `warn` prints `WARN`, a `::warning::` annotation and never fails. The `Smoke test
  image` step copies the FAIL and WARN lines into the job summary. FATAL means ONLY what stops boot, update, login or signature verification:
  a kernel and its initramfs, IMAGE_ID, the signature policy parses and covers this image (a `sigstoreSigned` entry for the image reference,
  its `keyPath` file present, `registries.d/<org>-<name>.yaml` with `use-sigstore-attachments: true`), the sudo and polkit PAM password
  fallbacks and the sudo wheel rule, the pam_u2f module file, sudoers and its fragment, `firewall-offline-cmd --check-config`,
  `rpm-ostreed-automatic.timer` exists, and the packages gdm, gnome-shell, mutter, systemd. EVERYTHING else is a `warn` or is not checked
  (other packages, compilers, os-release family and VERSION_ID, extensions, dconf, fish and niri files, vendor strings, scheduler, polkit,
  Cockpit and brew details, recipe lists, VM packages, the initramfs watermark, `just --summary`); missing and wrong-vendor packages are ONE
  aggregated warn each. The compiler smoke test and the scx kernel check in `build.yml` also only warn. Fatal outside the script: `bootc
  container lint --fatal-warnings`, the strict install transaction, the Secure Boot kernel check, `check_version_neutral.py`, the size
  limit, `validate-repos.sh` for repos that are neither Fedora nor ublue, `21-image-identity.sh`. A new check starts as `warn`; make it
  fatal only if a failure would leave a machine that cannot boot, update, log in or verify signatures.
  **Visibility** (2026-12-20): a failing `check`/`warn` prints the command's last 15 lines under the FAIL or WARN line, a fatal failure adds
  `::error title=Smoke FATAL::`, PASS lines are printed at the end in one collapsed log group, and the `What changed` step of `build_push`
  writes a table to the job summary (base index digest, brew and bins digests and version of this run next to the labels of the current `latest`;
  the os-release NAME, ID and VERSION_ID are NOT recorded as image labels, so only this run's values show). `aggregate_result.py` (the required
  check `Build and push image`) names the failed job and step and quotes the first `::error::` annotation of the run (`ci.run_summary`, needs
  `actions: read` and `checks: read`); `cosign_check.py` exits 6 when `cosign` is not installed (checked first, no retries); the
  `ci-failure-default` issue links the failed job and quotes the cause and the number of warnings.
  `tests/image/smoke-helpers.sh` sources the helper block between the `# --- helpers begin/end` markers.

## Rules

- Home- or user-level configuration (themes, icons, dotfiles) never goes in the image: a `ujust` recipe pulls it from its own repo
  (`ujust gnome-candy`). System files (PAM, sysctl, firewalld, `/etc` defaults) are fine in `system_files/`.
- Podman only. `sshd`, `tailscaled`, `cockpit.service` and snapper timers stay off. `mcelog.service` is not masked: its packaged unit skips
  itself without `/dev/mcelog`, our drop-in skips it on non-Intel CPUs.
- Automatic image updates stage: the base's `ublue-os-update-services` enables `rpm-ostreed-automatic.timer` with
  `AutomaticUpdatePolicy=stage`; image changes must not alter that. Our drop-in `50-octarine-retry.conf` adds a bounded retry
  (`Restart=on-failure`, `RestartSec=60`); `NetworkManager-wait-online` is enabled. `ujust toggle-updates` and `ujust update` use one table of
  sources (`lib/update-services.sh`: image, flatpak, distrobox, brew update, brew upgrade).
- No `u2f_keys`, private keys or `.env` in `system_files/` (the build guard and gitleaks reject them). `just` takes positional arguments only.
- Kernel arguments: the image ships NONE (Kevin, 2026-12-20; do not add any unasked). A deployment keeps one merged argument list, `kargs.d` only applies
  when a deployment is staged, and `rpm-ostree kargs --delete` drops a value whatever its source, so an image-shipped copy did not survive. The owner sets
  them on the machine with `rpm-ostree kargs`. The `hardware-setup` steps `amd-kargs` and `iommu` and `lib/kargs.sh` stay as the way to set them;
  arguments applied with `rpm-ostree kargs` are PENDING until the reboot, and a `bootc upgrade` before that reboot replaces them (staged from the booted
  deployment): reboot between applying one and the next image update (`kargs.sh` warns in the recipes).
- Commits: explicit paths, the message says why, no Co-Authored-By trailer. Never push `main`, never touch `cosign.key`. `AGENTS.md` is a
  notice for outside agents and does not apply to the owner's sessions.
- Scope: work only inside this repo; anything outside (another repo, a live machine, `rpm-ostree`, `sudo`) is a `Needs from hub:` request.
  Package names cannot be checked from the sandbox: the first CI build confirms them. Check shell blocks with `bash -n`.

## Recipes (`ujust`)

- **Files.** Ours: `60-custom.just` (all recipes below), `15-luks.just`, `40-nvidia.just`, `50-akmods.just` (the last three are empty stubs, see
  "The build"), `10-update.just`, `00-default.just`, `30-distrobox.just` (wrappers around the renamed base files), `75-octarine-virthost.just`
  (`virthost-setup`), and `usr/share/octarine-os/just/{motd,update,base-pieces}.just`.
- **Between two imported files the FIRST import wins** (just 1.59). A recipe in `60-custom.just` cannot replace a base recipe of the same name.
  Three patterns: ship a file of the same name (`15-luks`, `40-nvidia`, `50-akmods`), wrap the base file renamed to `<name>-base.just` and
  redefine single recipes (`10-update`, `30-distrobox`, `00-default`), or use a new name. Hide a base recipe by redefining it `[private]`.
  `just --justfile /usr/share/ublue-os/justfile --summary` must parse (the smoke test checks it).
- **`ojust`** (`/usr/bin/ojust`, root justfile `/usr/share/octarine-os/justfile`): an experimental second launcher that imports only our files,
  never the ublue package's; deliberately undocumented outside this file. Keep new recipes free of `/usr/lib/ujust` sourcing.
- **Conventions** (the skill `ujust-recipes` in the hub has the same rules; they agree): every public recipe has `[group('...')]` (Setup,
  Gaming, Toolbox, Appearance, System) and ONE `#` description line directly above it; usage goes into `--help`. Body: `#!/usr/bin/env bash`,
  `set -uo pipefail`, `[positional-arguments]` with `*args`. Unknown option or step: usage on stderr, exit 1 (2 for option errors in
  checklists). Checklists fail soft (report, continue, exit non-zero at the end) and start with NOTHING ticked (`menu_multi` ignores the
  preselect flag except `MENU_KEEP_SELECTED=1` for state editors like `toggle-updates`). Menus come from `lib/menu.sh` (`menu_multi`,
  `menu_one`, `menu_confirm`, return 3 = no handler, fall back to built-in prompts), only on a terminal; `--yes`, `--no`, `--only` and named
  steps never open one. No dividers or headings as selectable rows. Palette: ANSI 0-15 only. Scoped menus read `just --dump --dump-format
  json`, never `just --list`. Emoji: `lib/emoji.sh` (off for `NO_EMOJI`, `OCTARINE_PLAIN`, non-terminals). No aliases when a recipe is
  renamed. Anything that needs sudo says so and is never retried (YubiKey touch). American English.
- **Idempotence.** A second run changes nothing and says so; an interrupted run leaves nothing behind (EXIT trap). A step NAMED on the command
  line means "run it", but replacing a user's edited file still asks (default no). Every action prints its one-line undo. Back up before
  overwriting. Tests: every recipe gets a stub-based test; fake a terminal with `OCTARINE_MENU_FORCE_TTY=1`; never write the real home.
- **Recipe list** (details in the README table and `--help`): `user-setup`, `flatpak-preinstall`, `gaming-setup`, `niri-setup`, `gnome-candy`
  (runs recipes of candy-for-gnome `main` as the user; a new revision is shown and approved once), `toolbox` (distrobox definitions under
  `usr/share/ublue-os/distrobox/*.ini|.conf`: `gaming`, `rocm`; the `dev-toolbox` definition was removed 2026-12-20, the owner's dev box is a `fedora` distrobox he made by hand), `switch-image` (channels `latest` and `testing` of the one
  image, `--list`, enforced signature policy, warns about a pending kernel-argument change), `luks-tpm-unlock`, `sensors-setup`,
  `hardware-setup` (checklist of steps, each hidden without its hardware: sensors, AMD GPU/LACT/kargs/CPU gaming, rocm and its export,
  secure-boot, tpm-luks, fido-key, iommu, wake-on-lan), `scheduler`, `wake-on-lan`, `device-access`, `windows-dualboot`, `virthost-setup`, `toggle-updates`,
  `update`, `toggle-motd`. `gaming-setup` still has a `gamescope-session` step and `native_steam` detection written for the gx image (it
  reports "skipped" without the gx defaults file); they are candidates for removal.
- **`windows-dualboot`** (added 2026-12-20; `60-custom.just` calls `lib/windows-dualboot.sh`; test `tests/recipes/windows-dualboot.sh`). The image
  boots GRUB through bootupd with a static `/boot/grub2/grub.cfg` (no `/etc/default/grub`, no `grub2-mkconfig`) that sources `custom.cfg` near its
  end, so the recipe keeps ONE managed block (`# BEGIN/# END octarine windows-dualboot`: `set timeout=N` and a chain-loading `menuentry` for
  `\EFI\Microsoft\Boot\bootmgfw.efi`) in `/boot/grub2/custom.cfg`; other lines are kept, an existing block is replaced in place, a timestamped
  backup is kept. Default is a report; `--apply`, `--remove`, `--timeout N|keep`, `--esp DEV`, `--force`. Everything, the report included, runs in
  ONE root call (the script re-runs itself with `sudo bash <file> --as-root`; mounting the candidate ESPs needs root). It mounts every GPT ESP except
  the one at `/boot/efi` read-only/noexec/nosuid/nodev in a temp dir, requires exactly one with the boot manager, takes the FAT UUID from `lsblk`
  (lower-cased, GRUB prints FAT UUIDs in lower case; inference), and uses `os-prober` only as an informational second opinion. `/boot` is a
  read-only mount: it is remounted rw only for the write, an EXIT/INT/TERM trap remounts ro, and the file is read back and compared. It refuses
  without UEFI, without `grub.cfg` (systemd-boot or composefs), when `grub.cfg` never reads `custom.cfg`, with unbalanced markers, and when a
  Windows entry of the user's own already sits outside the block (`--force` overrides). Never runs `grub2-mkconfig`/`grub2-install`, never touches
  bootupd or the Linux ESP. A one-line `printf | sudo tee` of this file failed silently twice on the owner's machine, hence the single root script
  and the read-back. Not verified: a real boot through the entry (BitLocker may ask for the recovery key once). Per-recipe pitfalls: archive sections of the same names.

## Defaults that deviate from stock Fedora

- **PAM:** `pam_u2f sufficient` for sudo and polkit (touch instead of password; the password still works with no key registered; no PIN);
  30-minute sudo timeout. **Firewall:** zone `FedoraWorkstation` with named services (Sunshine Flatpak ports, Steam streaming, GSConnect, Tailscale), the
  wide high-port range removed; a zone naming a missing service makes firewalld silently fall back, so check with
  `firewall-cmd --check-config`. **sshd:** off, `45-hardening.conf` (no root login, no forwarding). **sysctl:** overcommit, `kptr_restrict`,
  `ptrace_scope`, high `vm.max_map_count`, BBR, zram, SysRq. **Cockpit:** the web service is a privileged container (Quadlet
  `cockpit-ws.container` from ucore, `quay.io/cockpit/ws:latest`, `AutoUpdate=registry`), started by `cockpit.service`, off by default; the host
  modules are RPMs. **Flatpak:** preinstall lists under `usr/share/flatpak/preinstall.d` (Bazaar is the software center), installed by
  `ujust flatpak-preinstall` from a desktop session.
  **Flathub only** (2026-12-20): Fedora's Flatpak runtime has no H.264 decoder (its openh264 is a placeholder), so Fedora-built Firefox could not play
  Twitch. `flatpak preinstall` has no remote option (the `.preinstall` format has only Install, Branch, IsRuntime, CollectionID) and, per upstream
  `flatpak_transaction_add_sync_preinstalled` (read on GitHub main, not checked against the shipped 1.18.6 source), it skips DISABLED remotes and
  adds a ref from every enabled remote that carries it. A stock Silverblue install has `fedora` enabled (the ublue `flatpak-add-fedora-repos.service`
  adds it disabled, but only on a first boot without its stamp file, and does not change a remote that already exists). So the recipe
  checks the SYSTEM remotes first: Flathub missing or disabled, or `fedora`/`fedora-testing` enabled, prints the exact `sudo flatpak remote-...`
  command and its undo and exits 1 (never changes a remote itself, never retries sudo); `--dry-run` reports the same and exits 0. A second run on
  correct remotes says 'Flathub only (nothing to change)'. Test: `tests/recipes/flatpak-preinstall.sh`. No smoke check: remotes are runtime state.
- **F13..F24 stay plain function keys** (2026-12-31): xkeyboard-config's evdev `symbols/inet` maps them to XF86 multimedia keysyms, so the mouse's F13..F20 hit GNOME media keys. `etc/xkb/symbols/custom` + `etc/xkb/rules/evdev` (libxkbcommon searches `/etc/xkb` first) define the option `custom:f13_f24`, and `90-octarine-os` sets it as the `xkb-options` default. Test: `tests/image/xkb-f13-f24.sh`.
- **System-wide GNOME defaults:** `etc/dconf/db/distro.d/90-octarine-os` (compiled by `dconf update` in `build.sh`; the user's own settings win),
  `zz-octarine-login-screen.gschema.override`, fish vendor snippets (`usr/share/fish/vendor_conf.d`), GameMode ini, a Proton environment
  snippet that sets FSR4 only on AMD GPUs, `fastfetch` config, the motd (`/usr/libexec/octarine-os/motd`, one script, one switch
  `ujust toggle-motd`, interactive shells only), plymouth theme and logo files (`usr/share/octarine-os/logo`). Selection rule for anything
  taken from the owner's dot-files repo: include only what suits any user and needs nothing personal; when in doubt exclude. Details:
  archive "System defaults", "Logo files", "The motd".
  `octarine-logo.png` (GDM login logo and Plymouth watermark, one file, 326x50 since 2026-12-20, 70% of the old 465x72; Plymouth draws the
  watermark at native size) is the `dark-full` source resized with Lanczos; regenerate from it, never resample the small file.
- **niri and Noctalia** (optional packages, a second session at login): configs in `/etc/niri/*.kdl`, `ujust niri-setup` writes the user part
  (config, portal file, keybind layout, Noctalia polkit agent). Archive "niri setup".
- **Boot menu** (`octarine-keep-deployments.service` at each boot): keeps the newest three deployments of the latest kernel and one of each of
  the two kernels before it (at most five), unpins the rest; the booted deployment is always pinned. Archive "Boot menu".
- **Hardware targeting:** AMD-only settings are guarded by a DRM vendor check, never set for everyone. ROCm is not in the image: the `rocm`
  step of `hardware-setup` creates a rootless distrobox (`rocm.ini` stays; it carries `libdrm-devel` so `rocm-smi` finds the unversioned `libdrm_amdgpu.so`;
  `rocminfo` lists the owner's gfx1201 GPU, no compute workload was run). Boxes export binaries only with `--export`.

## Forking

Edit `config/image.env` (`IMAGE_NAME`, `REPO_ORGANIZATION`, `IMAGE_DESC`), generate a key (`COSIGN_PASSWORD="" cosign generate-key-pair`), commit
`cosign.pub`, create a protected environment `signing` limited to `main` and `testing` with the private key as the `SIGNING_SECRET` secret,
never commit `cosign.key`, review `build.sh` and `system_files/`, enable Actions and make the GHCR package public. The rulesets for `testing`
and `main` are applied by the hub (checks listed under "Branching and CI").

## Other personal system defaults (2026-12-20, one user)

- `usr/share/wireplumber/wireplumber.conf.d/51-scarlett-buffer.conf`: 2048-frame ALSA periods and 512 headroom for the Focusrite Scarlett (pro-audio profile;
  256 crackled when the CPU was briefly busy). `etc/ssh/sshd_config.d/45-hardening.conf` now also allows key pairs only (`PasswordAuthentication no`,
  `KbdInteractiveAuthentication no`, `PubkeyAuthentication yes`, `AuthenticationMethods publickey`); sshd stays off. Test: `tests/image/boot-hardware.sh`
  (WirePlumber bracket balance, `sshd -t` and `sshd -T` against a throwaway host key).
- Desktop defaults (same date): `90-octarine-os` sets `idle-delay=uint32 2700`, `lock-delay=uint32 0` and `lock-enabled=true` (blank and lock after 45
  minutes); the motd script exits silently for root. Test: `tests/image/desktop-defaults.sh` (`dconf compile` into a temp file, the motd with a stub `id`).
- `systemd-remount-fs.service` is masked (`etc/systemd/system/systemd-remount-fs.service` is a symlink to `/dev/null`; the repo carries it as a git symlink and
  the build's `cp -a` keeps it): it failed on every boot because the root is a read-only composefs overlay (`fsconfig() failed: overlay: No changes allowed in
  reconfigure`). Test: `tests/image/remount-mask.sh`.
- Flatpak preinstall lists: `gnome`, `mozilla`, `tools` and `kevin` (the owner's own apps, added 2026-12-20; the one-user rule applies). Steam, Lutris, ProtonUp-Qt and LACT are
  installed by the gaming recipes and Gear Lever by `user-setup`, so they are not in a list. Test: `tests/image/preinstall-lists.sh` (every header parses, `Branch=stable`
  follows, no id twice).
