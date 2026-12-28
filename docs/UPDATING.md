# Updating pdf_manipulator

Maintenance recipes. For architecture see [`ARCHITECTURE.md`](ARCHITECTURE.md).
For capability status see [`CAPABILITY_ROADMAP.md`](CAPABILITY_ROADMAP.md).

---

## Vendored forks

Four git submodules, each a fork of the upstream repo with a named
patch branch.

| Crate | Upstream | Fork | Branch | Base tag | Submodule |
|---|---|---|---|---|---|
| pdf_oxide | [`yfedoseev/pdf_oxide`](https://github.com/yfedoseev/pdf_oxide) | [`whuppi/pdf_oxide`](https://github.com/whuppi/pdf_oxide) | `pdf_manipulator/0.3.78-patches` | `v0.3.78` | `vendor/pdf_oxide/` |
| office_oxide | [`yfedoseev/office_oxide`](https://github.com/yfedoseev/office_oxide) | [`whuppi/office_oxide`](https://github.com/whuppi/office_oxide) | `office_kit/0.1.16-patches` | `v0.1.16` | `vendor/office_oxide/` |
| tiny-skia | [`linebender/tiny-skia`](https://github.com/linebender/tiny-skia) | [`whuppi/tiny-skia`](https://github.com/whuppi/tiny-skia) | `pdf_manipulator/0.12.0-patches` | `v0.12.0` | `vendor/tiny_skia/` |
| ttf-parser | [`harfbuzz/ttf-parser`](https://github.com/harfbuzz/ttf-parser) | [`whuppi/ttf-parser`](https://github.com/whuppi/ttf-parser) | `pdf_manipulator/0.25.1-patches` | `v0.25.1` | `vendor/ttf_parser/` |

**Terms used in this doc:**

| Term | Means |
|---|---|
| upstream | The project our fork tracks: `yfedoseev/pdf_oxide` (and `yfedoseev/office_oxide`, `linebender/tiny-skia`, `harfbuzz/ttf-parser`). Its git remote in the submodule is `upstream`. We never change it; S1 takes its releases into our fork. |
| our fork | `whuppi/pdf_oxide` (and `whuppi/office_oxide`, `whuppi/tiny-skia`, `whuppi/ttf-parser`), the git remote `origin`. Every change we make to the engine is a commit on our fork's patch branch. |
| upstream code | A file in our fork that came from upstream. We change it only between patch markers (S2), so S1 can rebase our patches onto the next upstream release. |
| fork-only code | `src/host/` in our fork (pdf_oxide only). Upstream has no such folder, so it needs no markers and S1 never rebases it. tiny-skia and ttf-parser have no fork-only folder: every file of them is upstream code. |

No recipe here sends a change upstream. Contributing to upstream is a
separate, optional choice of the maintainer.

pdf_oxide depends on office_oxide, tiny-skia and ttf-parser as path dependencies
(`office_oxide = { path = "../office_oxide" }`,
`tiny-skia = { path = "../tiny_skia" }`, which builds its `path/`
sub-crate `tiny-skia-path` from the same submodule, and
`ttf-parser = { path = "../ttf_parser" }`). Page rendering needs
the tiny-skia fork because a page is painted in bands of rows and the
bands must give the bytes of the whole page: a vertical clip advances an
edge instead of chopping it, and gradients do not depend on the band
origin. The PDF/A check of glyph widths needs the ttf-parser fork because
upstream gives no width for a glyph of a CID-keyed CFF font.
wasm-bindgen + wasm-opt run as library calls inside the fork's
`bindgen_runner` workspace crate, version-pinned by the same
`vendor/pdf_oxide/Cargo.lock` as the engine's wasm-bindgen dependency
— nothing to install, nothing to hardcode.

The shipped library is built from the crate in `engine/`, which depends on
the fork by path and repeats its release profile. Its committed `Cargo.lock`
locks the fork's versions: after `vendor/pdf_oxide/Cargo.lock` changes, copy it
over `engine/Cargo.lock` and run `cargo metadata --manifest-path
engine/Cargo.toml`, which prunes it (`test/hook/engine_crate_test.dart` fails
until you do).

### Bumping a fork's base tag — update every place it lives

A base tag lives in more than one spot; change all of them together or they
drift (a stale `baseTag` once slipped past review here). For pdf_oxide moving
to a new upstream `vX.Y.Z`:

1. the fork's patch branch — rename to `pdf_manipulator/X.Y.Z-patches`; its
   name is what `analyze.sh` reads when the submodule is on that branch
2. `build.json` → `baseTag` — `analyze.sh`'s base of pdf_oxide's warning-diff
   on any other branch and detached. CI checks the submodule out detached, so
   this is the value CI actually uses; it MUST equal the branch's version.
   The other forks have no entry there: off a `-patches` branch `analyze.sh`
   reads their base tag from `tool/fork_notices.tsv` (step 4)
3. the **Branch** and **Base tag** columns in the table above
4. the sha256 rows of that fork in `tool/fork_notices.tsv`, taken from the new
   tag (`git -C vendor/<fork> show vX.Y.Z:<file> | shasum -a 256`), and the
   base tag column of those rows; read the new tag's licence and policy files
   first (see [Licence notices](#licence-notices))
5. `NOTICES`: `make notices`, then commit it

office_oxide is the same, under its own branch name and `v0.1.16`. tiny-skia
is the same, under `pdf_manipulator/X.Y.Z-patches` and its own tag (`v0.12.0`);
it has no `build.json` entry. ttf-parser is the same, under its own tag
(`v0.25.1`), and has no `build.json` entry either.

### The fork contract

Each fork carries exactly these refs — anything else is debris and
gets deleted on sight:

| Ref | Why it exists |
|---|---|
| `main` | Clean mirror of upstream main. Synced in S1 step 5; never carries our commits. |
| The patch branch | All our patches, rebased onto the base tag. The only branch the submodule points at. |
| Replaced patch branches | The patch branch of each earlier base tag, kept as it was when S1 replaced it. Every commit of this repo's history points its submodule at a commit on one of them; deleting one leaves those commits pointing at nothing, so an old checkout or a bisect can no longer fetch the engine. Never deleted. |
| `v*` tags | Rebase bases. `make analyze` and the fork test check of `make test-guards` compare each fork with its base tag (the patch-branch name, `build.json` or `tool/fork_notices.tsv`), fetching the tag where the checkout lacks it and failing where they cannot, so the tag must exist on the fork. |

Debris that does NOT belong on a fork: `dependabot/*` branches,
upstream feature/release branches (fork-time copies, instantly stale),
and upstream's Go-binding `go/*` tags. Delete with
`git push origin --delete <ref>` — every such ref still exists on
upstream, so deletion loses nothing.

Never `git push --mirror` a working fork: mirror mode deletes every
remote ref that doesn't exist locally, including `main` and any patch
branch not currently checked out.

### Licence notices

`NOTICES` at the package root carries the licence notices of the code the
release binaries are built from: this package's own MIT licence first, then
every crate of the release's feature sets and targets, the Rust standard
library, the bundled fonts and the Adobe CMap data. It
is in Flutter's licence file format, so a Flutter app shows it on its licence
page, and the release attaches the same bytes as `NOTICES.txt`. `make notices`
writes it from `engine/Cargo.lock`, `build.json`, `RUST_VERSION` in
`tool/versions.env` and `tool/notices/notices.toml`, which also holds the
licence allowlist, the crates whose package has no licence file and the
fonts' checksums. Never edit `NOTICES` by hand.

| Step | The wall that catches a miss |
|---|---|
| Run `make notices` and commit `NOTICES` after any change of the lockfile, `RUST_VERSION`, a font or `notices.toml` | `make check-notices`, in `make test-guards` |
| A crate arrives under a licence that `notices.toml` does not accept: read its terms, then add the licence to `accepted` | `make check-licenses`, in `make test-guards` (cargo-deny, the same list) |
| A crate arrives with no licence file in its package: add a `clarify` entry (a file of the package or of its repository at the published commit, with its checksum), or a `separate` entry when no text exists anywhere | `make notices` fails and names the crate |
| The colour profile of the PDF/A output intent (`src/compliance/srgb_v2_magic.icc`, CC0) is replaced: read the new profile's licence, then record its source, licence and checksum under `[profile]` in `notices.toml` | `make notices` fails on another checksum or copyright tag |
| A font is added, replaced or changed: read its licence, compress it (`brotli -q 11 -w 24 -o <name>.face <name>.ttf`), put the checksum of the TrueType file in its group of `notices.toml` and its licence file beside the `.face` file in the fork, and pin the SHA-256 of the TrueType file in the engine test of `host/font_embed/faces.rs` | `make notices` fails on a font with no row or another checksum; the engine test fails on a face that decodes to other bytes; `make verify-tarball` requires the licence files |
| Rebase a fork onto a new base tag: read the new tag's `LICENSE*`, `NOTICE`, `TRADEMARKS.md`, `FORKS.md` and `CLA.md`; a changed licence or policy is the user's decision, not a rebase detail. Then update the rows of `tool/fork_notices.tsv` | `tool/check_fork_notices.sh`, in `make test-guards`, fails on a file whose bytes differ from its row |
| Keep the fork's README banner (the first line is the patch marker `what this fork is`) | `tool/check_fork_notices.sh` |
| Add a licence file of a fork to the pub archive's required list | `make verify-tarball` fails when an upstream ignore rule strips one |
| Attach `NOTICES.txt` to the release | the `Verify all binaries present` step of `release.yml` lists it |

What no wall can catch: the words of a changed policy file. The checksum
only makes someone open it.

`Liberation` fonts: `src/compliance/fonts/LICENSE-Liberation` is the licence
file of the Liberation 2.1.5 release, kept beside the fonts as a plain new
file of the pdf_oxide fork (it carries no patch marker, being no upstream
code). `make notices` reads the fonts' licence text from it. The fonts are
kept brotli-compressed (`*.face`, 1.9 MB against 4.4 MB; a name no host takes for an encoding): to read one,
`brotli -d -c <name>.face > <name>.ttf`.

The ZapfDingbats face, `PdfManipulatorDingbats-Regular.face`, is built from two Noto
releases and Adobe's ZapfDingbats metrics by the fork's
`tools/dingbats_face.py`, which names the releases and the commands; its licence
is `src/compliance/fonts/LICENSE-Dingbats`.

### Advisories and pre-releases

`make check-advisories`, in `make test-guards`, reads the RustSec database
against `engine/Cargo.lock`, the lock the release is built from: a
vulnerability, an unmaintained crate or a yanked one fails. A row under
`[advisories]` of `tool/notices/notices.toml` lets one through, with its
reason.

Two crates of the signature code are pre-releases, `cms` 0.3 and `pkcs12`
0.2: `p12-keystore`, which reads PKCS#12 certificates, pins them, and neither
has a release of that line. Move to the releases when `p12-keystore` does.

### Adding a fork

1. Make the fork repository and its patch branch, disable Actions on it (below),
   and put the README banner (`<!-- ── pdf_manipulator patch: what this fork is ── -->`
   up to the end marker) at the top of its README.
2. Add the submodule at `vendor/<name>` (`.gitmodules`), the row of the table
   in "Vendored forks", and the path to the lists of `tool/check_patch_markers.sh`
   when the fork is a Rust crate with upstream code.
3. List its licence and policy files with their sha256 at the base tag in
   `tool/fork_notices.tsv`; a submodule with no row fails
   `tool/check_fork_notices.sh`.
4. Add its licence files to `requiredFiles` of `tool/verify_tarball.dart`.
5. Run `make notices` and `make check-licenses`; a new crate under a new
   licence needs the review in the table above.

### Disable Actions on the fork

A vendored fork is consumed as **source** — the parent repo's own CI
(`make test-rust` / `build-wasm` / `check`) is the gate. The fork's inherited
upstream workflows (Release, language-binding CI, CodeQL, OpenSSF Scorecard,
scheduled scans) validate nothing this repo uses. On each fork, once:

**Settings → Actions → General → "Disable actions for this repository".**

- **Free-tier drain.** Public-repo Actions are free but not unthrottled — a
  fork's heavy Rust/scan pipelines burn org-wide runner allocation and can
  throttle the whole org's hosted runners (every repo's jobs stuck "Waiting for
  a runner"). One vendored Rust fork here ran 40 workflows in two weeks,
  producing nothing the parent consumes.
- **Accidental publish.** S1 pushes the patch branch and a `v*` tag to the fork
  on every bump; an upstream `on: push tags` Release pipeline fires on that tag
  and can cut a GitHub release / publish a package from your mirror. Disabling
  defuses it.
- **Off by default.** Our fork is home; upstream is only the base. Routine
  fork work (patches, rebases, tag moves) never needs the fork's own CI; the
  parent's CI is the gate. The one exception is a pull request to upstream
  that the maintainer chose to open: flip Actions on for that one PR, then back
  off. Off is the resting state.

Disable at the **setting** level — never delete the workflow YAMLs. Deleting
them diverges the mirror from upstream and breaks the clean rebase-on-tag in
S1; the files stay byte-identical to upstream and just never fire.

---

## When to update

| Trigger | Recipe |
|---|---|
| pdf_oxide upstream release | [S1 — Bump upstream](#s1--bump-upstream) |
| Edit a Rust patch | [S2 — Edit patches](#s2--edit-patches) |
| Add a read/stream op | [S3 — Add read op](#s3--add-read-op) |
| Add an editor mutation | [S4 — Add editor mutation](#s4--add-editor-mutation) |
| Rebuild WASM | [S5 — Rebuild WASM](#s5--rebuild-wasm) |
| Release a version | [S6 — Release](#s6--release) |
| Before committing any Rust patch | [S7 — Verify our-code warnings](#s7--verify-our-code-warnings) |
| Preview the pub.dev changelog | [S8 — Preview changelog](#s8--preview-changelog-before-pubdev-publish) |
| Add a test fixture | [S9 — Add a test fixture](#s9--add-a-test-fixture) |
| Before a release, and with every S1 | [S10 — Take fixes from other forks](#s10--take-fixes-from-other-forks) |
| The fuel wall reports a changed total | [S11 — The engine's work changed](#s11--the-engines-work-changed) |
| A change of zig, cargo-zigbuild or the Rust pin | [Linux toolchain](#linux-toolchain) |

---

## Flutter version pinning

`.fvmrc` (root, plus one in each app folder: `example/` and
`example_trimmed/`, all at one version) is the single source of truth for
the Flutter SDK version. Never hardcode the version anywhere else. The
`flutter-sdk` job of `upgrade-check.yml` bumps every `.fvmrc`, the `lockfiles`
job refreshes every committed `pubspec.lock`, and Dependabot has one `pub`
entry per package folder. `test/guards/update_owners_test.dart` enforces both
the Dependabot entries and the one version.

`upgrade-check.yml` runs daily and splits the work by risk into two draft
PRs. The `pins` job re-hashes the current pins to catch a repoint, then bumps
every pinned version Dependabot can't see (the tools and verified binaries in
`tool/versions.env`, binary sha256s recomputed from the upstream assets) onto
`chore/pins`. The
`lockfiles` job refreshes `pubspec.lock` onto `chore/lockfiles`. Review, test,
merge each when ready.

### Upgrading Flutter

The SDK PR (`chore/flutter-sdk`) changes only the `.fvmrc` pins. A Flutter
release can also need changes in the project: code on a changed API, the
Android build files, the iOS and macOS setup. A developer makes them on the
same branch, in two passes that catch different things.

1. **The migration guides: what changed.** Read the
   [breaking changes](https://docs.flutter.dev/release/breaking-changes) and
   the [release notes](https://docs.flutter.dev/release/release-notes) of every
   release between the old pin and the new one. For each change, search this
   repo for what it touches and apply its migration. Run the `dart fix` code a
   guide names, then `dart fix --apply` once more. Pin any dependency that
   `dart fix` adds as `any` to the version that resolves.
2. **The app template: what a new app looks like.** The example apps are what
   developers copy, so they match the new version's app template. Create a
   fresh app in a scratch folder with the new SDK, with the same platforms
   and the same dependencies as the example (a plugin can change what the
   template generates):

   ```sh
   fvm flutter create --org com.example --project-name pdf_manipulator_example \
     --platforms android,ios,macos,linux,windows,web <scratch>/app
   ```

   Diff each platform folder (`android/`, `ios/`, `macos/`, `linux/`,
   `windows/`, `web/`), plus `.metadata`, the `.gitignore` files and
   `analysis_options.yaml`, against `example/` and `example_trimmed/`. Copy
   Xcode project files across whole; never edit a `project.pbxproj` by hand,
   with one exception: a local build writes `DEVELOPMENT_TEAM`, the signing
   team of the developer's own Apple account, and that line is deleted. A
   fresh template has none, and CI builds for the simulator unsigned.

   Decide each difference from the diff itself. A difference the app needs
   carries a comment beside it, in its own file, that says why. Read that
   reason against the new version: keep the difference only when the new
   version still needs it, and update its comment. A difference with no
   comment and no reason is drift: take the template's version. A difference
   you keep or add gets its comment in the same PR. Where a file format
   allows no comment (a JSON file, an Xcode project), the reason goes in the
   nearest file that does and names the file it explains.

Then run `flutter analyze` in both apps and `flutter build <platform>
--config-only` for Android, iOS and macOS. Read every row of the pull
request's `Checks` run. Merge the upgrade whole, or keep it open: never half
of it.

---

## Linux toolchain

The released Linux libraries are linked by zig, through cargo-zigbuild, against
the glibc floor `LINUX_GLIBC_FLOOR`, so that they load on systems older than the
one that builds them. The pins are in `tool/versions.env`, the install is
`tool/zig/install.sh`, and `make compile-linux` builds both architectures.

zig links its own unwinder, and the engine needs unwinding to keep a panic a
failed operation. A change of zig, cargo-zigbuild or `RUST_VERSION` therefore
runs `make check-linux-unwind` on a Linux host, x64 or arm64, before it merges.
`make check-linux-glibc RELEASE=<dir>` reads what the built libraries ask of
the system; the release runs that one itself.

---

## Compression bench

Dependabot bumps the exact `pdf_document` pin in `tool/bench`. `bench.yml`
runs `make bench-gate` on that PR and weekly. A red gate means pdf_document
produced a smaller file than ours at the same or better quality (its worst
RMSE no higher and its worst SSIM no lower), or our output lost pages, text
or (lossless) pixels. A smaller file that is also worse is printed as a note
and does not fail: the gate never rewards throwing quality away. Read their changelog and diff for the release, then open a
task to port the idea or fix the regression. Never loosen the gate.

---

## S1 — Bump upstream

### 1. Discover what's new

```sh
cd vendor/pdf_oxide
git fetch upstream --tags
git log --oneline vOLD..vNEW
git diff vOLD..vNEW -- src/document.rs src/editor/document_editor.rs | grep "^+.*pub fn"
```

Read the log for fixes that overlap our patches — upstream regularly
lands the same class of fix (appearance streams, word spacing). Where
upstream's version supersedes a patch of ours, the rebase drops ours
and takes upstream.

### 2. Check conflict risk

Run over every file we patch. The markers ARE the list — never
maintain one by hand:

```sh
for f in Cargo.toml $(grep -rl "pdf_manipulator patch" src/ --include="*.rs"); do
  count=$(git diff vOLD..vNEW -- "$f" | wc -l | tr -d ' ')
  [ "$count" -gt "0" ] && echo "RISK : $f ($count lines)" || echo "clean: $f"
done
```

### 3. Rebase

```sh
git switch -c pdf_manipulator/NEW-patches pdf_manipulator/OLD-patches
git rebase vNEW
(cd ../.. && make test-rust)
(cd ../.. && make check-keep-sets)
```

Resolve conflicts commit by commit. `Cargo.lock` conflicts: take the
base (`git checkout vNEW -- Cargo.lock`) and let cargo re-add our
feature deps on the next build. `make test-rust` runs every test of the
three crates through cargo-nextest, the `tests/` tree included (not
`--lib`), which catches signature drift the lib tests miss. `make check-keep-sets` compiles
every keep-set for both targets, so upstream code that uses something
one of our feature gates removes fails here, before any wasm build.

### 4. New patch branch

Step 3 rebased a new branch made from the old one, so the old branch keeps its
commits.

```sh
git push origin pdf_manipulator/NEW-patches
gh api -X PATCH repos/whuppi/pdf_oxide -f default_branch=pdf_manipulator/NEW-patches
```

The patches branch is the fork's default branch on GitHub, so a visitor lands
on our code and on the README that says what the fork is. The old branch stays
on the fork (see "The fork contract"): this repo's history points at its
commits.

### 5. Sync the fork mirror

```sh
git push origin refs/remotes/upstream/main:refs/heads/main
git push origin refs/tags/vNEW
```

Keeps the fork contract (see "Vendored forks" above): `main` stays a
clean mirror, and the new base tag exists on the fork so `make
analyze` and future rebases can resolve it from a fork-only clone.
The `main` push is a fast-forward; if it isn't, the mirror drifted —
investigate before forcing.

### 6. Rebuild + verify

```sh
cd ../..
make build-wasm
make clean
make check
make shake-audit
```

`make shake-audit` builds the core-only binary and runs the trim
probes against it; see [S5b](#s5b--measure-sizes) for its modes.

A bump changes the lockfile, so `make check` fails in `test-guards` until
`make notices` was run and `NOTICES` committed, and until the fork's rows in
`tool/fork_notices.tsv` match the new base tag; see
[Licence notices](#licence-notices) for what to read first.

### 7. Commit

```sh
git add vendor/pdf_oxide web_assets/
git commit -m "build: sync upstream vNEW + rebuild WASM"
```

### What the tiny-skia fork changes

A `Pixmap` or `Mask` has an `origin`: the position of its top-left pixel in
a larger device plane. Everything drawn into it is given in the plane's
coordinates and is mapped by the caller's transform in full; the origin is
removed afterwards in whole pixels (in fixed point for edges, as an integer
added to the pixel row for shaders, as a blitter offset for rects). The
page renderer paints a page as bands, each a pixmap with an origin, so a
band holds the bytes the whole page holds. The same machinery carries
`DrawTiler`'s tiles (sub-windows, nothing translated by a float).

A source pixmap with an origin is sampled the same way. `Pixmap::draw_pixmap_in(area, window, ...)` paints `area`, the whole image's rectangle, under
the transform, and the pixels come from `window`, a part of the image at its
origin. The sample positions are left as the transform gives them (folding
the origin into the transform would round them differently for each window)
and the sampler takes the whole-number origin off just before it looks a
sample up (`SamplerCtx::origin_x`, `origin_y`), so every window of an image
gives the pixels the whole image gives, edges included, as long as the window
holds every sample a pixel needs and the taps of its filter (three beside
them is enough for bicubic). The page renderer draws an image band by band
this way (`host::images::stream`). `draw_pixmap` keeps its meaning and sends
the origin the same way.

The patch also cuts a vertical clip differently: an edge is not chopped at
the top or bottom of the window, its scan is advanced to the first visible
row (`Edge::advance_to`). The exactness has these limits, stated so a
change in a caller is not a surprise:

- A window must span the columns of the raster. The sides of a path are
  still chopped at the window's columns, so a narrower window can differ
  from the same columns of the whole.
- An edge that runs more than `rows_of_reach` rows (at most 4096) past the
  window is chopped there, because the scan's fixed point holds 8191 rows.
- A rect fill goes through the rect path only while the plane is within
  32767 pixels, and through the path fill beyond.
- Coordinates beyond `i32` fixed point (8.3 million pixels) saturate, as
  they did.
- A non-anti-aliased hairline is still chopped at the window's rows.

The conventions of the upstream tests that changed are in the notes above
them in `tests/integration/`.

### What the ttf-parser fork changes

`cff::Table::glyph_width` gives the width of a glyph of a CID-keyed CFF
font. Upstream returns `None` for one: the width of a glyph is its
charstring's first operand added to the `nominalWidthX` of its Private DICT,
or that Private DICT's `defaultWidthX` when the charstring gives none, and in
a CID-keyed font the Private DICT is the one of the Font DICT that FDSelect
picks for the glyph. The fork reads those two values from that Private DICT
(`parse_cid_widths`) and then does what upstream does for a name-keyed font.
`validatePdfA` compares the widths of the font dictionary with the program's
through this call (`host/pdfa_graphics/glyphs.rs`). The proof is
`cid_glyph_width` in `tests/tables/cff1.rs`. The same change, without
markers, is the pull request to upstream; when upstream releases it, S1 drops
the patch.

### S1 for tiny-skia

The same routine, run in `vendor/tiny_skia`, with these differences:

- the tag is `vNEW` of `linebender/tiny-skia` and the branch is
  `pdf_manipulator/NEW-patches`;
- the default-branch step names the fork: `gh api -X PATCH
  repos/whuppi/tiny-skia -f default_branch=pdf_manipulator/NEW-patches`,
  run before the old branch is deleted;
- step 3 runs the fork's own tests as well (`make test-rust` runs
  `cargo nextest run --workspace` in `vendor/tiny_skia`), because the
  fork carries tests of its own (S2);
- the rebase carries the README notice at the top of `README.md`; it is a
  patch block like any other;
- `pdf_oxide` needs no change: its path dependency has no version to
  bump, but check that `tiny-skia`'s own version still satisfies what
  `pdf_oxide` uses of its API, and let cargo refresh
  `vendor/pdf_oxide/Cargo.lock`;
- there is no `build.json` entry; the base tag lives in the table above
  and in the branch name.

### S1 for ttf-parser

The same routine as tiny-skia, run in `vendor/ttf_parser` against
`harfbuzz/ttf-parser`, with these differences:

- the fork's default branch is `main`, a mirror of upstream's; the step that
  renames the default branch does not apply;
- `make test-rust` runs the fork's tests (`cargo nextest run` in
  `vendor/ttf_parser`); the rebase carries `cid_glyph_width` with the patch;
- `pdf_oxide` names no version of it (a path dependency), but let cargo
  refresh `vendor/pdf_oxide/Cargo.lock`, `tool/memprobe/Cargo.lock` and
  `tool/fuelprobe/guest/Cargo.lock`, which carry the crate without a
  registry source;
- when an upstream release gives the width of a CID-keyed font itself, drop
  the patch, the README notice and the path dependency in the same pass:
  `ttf-parser = "X.Y"` goes back into `vendor/pdf_oxide/Cargo.toml`, the
  submodule, its rows here and every `vendor/ttf_parser` entry of the build
  hook, the guards, the Makefile, the analyze and prune scripts and the CI
  actions go with them.

---

## S2 — Edit patches

Every change happens in our fork. `src/host/` is fork-only code: edit it
freely, with no markers (the folder itself is the marker). Everything
outside `host/` is upstream code: **mark every change there** with paired
`── pdf_manipulator patch ──` / `── end pdf_manipulator patch ──`
lines. Blocks do not nest, and every open has its end;
`tool/check_patch_markers.sh` (run by `make test-guards`) fails on an end
without an open, an open never closed, an open inside an open, and any
line that mentions the phrase but is neither marker form. The markers are
the full list of what we changed in upstream code:

```sh
cd vendor/pdf_oxide
grep -rl "pdf_manipulator patch" src/ --include="*.rs"
cd ../..

make test-rust
make check-keep-sets
make build-wasm
make check
```

**Verify zero warnings:** `make analyze` checks Rust warnings in our
patched lines automatically (see [S7](#s7--verify-our-code-warnings)).

**Tests in the fork: prove from Dart first.** A patch proves itself from
this repo, in `test/ops/`, at the level a consumer sees (rendered pixels,
saved bytes, per ARCHITECTURE.md's testing section). When the engine bug
needs a PDF that no other writer makes, add a fixture to
`test/fixtures/handwritten.dart`.

tiny-skia and ttf-parser are the exception: they have no fork-only
folder, and their patches (a pixmap that shows a window of a larger plane;
the width of a glyph of a CID-keyed CFF font) can only be proved at the
level of their own output, so the forks carry tests of their own, in
their `tests/` and in test modules of their `src/`, each between patch
markers (`tests/windows.rs` is tiny-skia's proof, the three goldens it
changed carry a note; `cid_glyph_width` in `tests/tables/cff1.rs` is
ttf-parser's). `tool/check_fork_tests.sh` leaves both outside the
wall, and `make test-rust` runs their tests. Every rebase carries them, as
for any patch.

Upstream code and `tests/` never get a test of ours (in pdf_oxide). Every S1 rebase
has to carry such a test onto the next base tag, and the patch markers
do not list it, so nobody sees what it costs.

A Rust test of ours lives in fork-only code (`host/`), which is never rebased. A file of
ours outside `src/host/` holds no tests either. There are
three kinds:

- **Pure unit tests**, in a `#[cfg(test)]` module beside the code: the
  executor thread budget, the shared-buffer byte layout, a CCITT polarity, a PNG
  predictor round trip. They use no PDF bytes, no `PdfDocument` and no
  `DocumentEditor`.
- **Engine proofs**, in `host/engine_proofs/`: a test that opens a
  document because no Dart battery can see what it proves. Two cases
  qualify: a path that only the Rust API reaches (for example
  `write_incremental`), and an internal property that never reaches the
  bytes or pixels (for example how often an object stream is decoded).
  The test's doc comment names its case. When a Dart battery can make the
  proof, the proof goes in the battery. If a test needs a private engine
  item, add the smallest `pub(crate)` accessor inside a patch block.
- **Trim probes**, in modules whose name contains `trim_probe`, under
  `#[cfg(all(test, not(feature = "…")))]` in `host/dispatch.rs`.
  `tool/shake_audit.sh` runs them against a trimmed build. They open a
  minimal in-memory PDF to prove that an excluded op answers with the
  typed "not enabled in this build" error. No Dart test can be compiled
  against that build.

A proof that bounds time reads the thread's CPU clock (`host/cpu_clock.rs`),
never the wall clock: the wall clock counts every other test in flight, so a
busy machine fails it. The clock runs on Linux, macOS and Windows, so no
timing proof is skipped on any runner. Upstream's own timing guards in
pdf_oxide's `tests/` read the same clock (`pdf_oxide::host::cpu_clock`), a
marked line in each guard; an S1 rebase carries them, and a new upstream
timing guard gets one.

`make test-guards` enforces all of this (`tool/check_fork_tests.sh`): no
`#[test]` added to upstream code since the base tag, no document in a
`host/` test outside `engine_proofs/` and the trim probes, a doc comment
on every engine proof, no file of ours added under `tests/`, and no wall
clock (`Instant::now`, `SystemTime::now`) in an engine proof.

Prior art: #161 had the same shape as #215, an engine-side forms bug. It
landed as a hand-written fixture plus battery cases here, with the
submodule bumped and no Rust test.

**Watch for a detached submodule.** `git submodule update` leaves
`vendor/pdf_oxide` on a detached HEAD, so a commit made after it lands on
no branch and `git push` reports "Everything up-to-date" while pushing
nothing. Check before committing, and re-point the branch if it happened:

```sh
cd vendor/pdf_oxide
git branch --show-current           # empty = detached
git branch -f <branch-name> HEAD && git checkout <branch-name>
```

**Commit AND push the submodule, or CI will fail:**

```sh
cd vendor/pdf_oxide
git add -A && git commit -m "patch: <description>"
git push origin <branch-name>
cd ../..
git add vendor/pdf_oxide
git commit -m "build: update submodule — <description>"
```

---

## S3 — Add read op

| Step | File | Action |
|---|---|---|
| 1 | `host/dispatch.rs` | Typed function + result struct |
| 2 | `host/ops/<unit>.rs` + `host/ops/registry.rs` | `op_unit!` with its handler (call dispatch, encode response) and its registry row |
| 3 | `protocol/op.dart` | Add `EngineOp` value |
| 4 | `protocol/codec.dart` | Request builder + response decoder |
| 5 | `ops/pdf_doc.dart` | Public method |
| 6 | Tests | Core + stress |
| 7 | Build | `cargo test --lib` → `make build-wasm` → `make check` |

wire_sync_test catches parity drift — missing step 2 = test failure.

---

## S4 — Add editor mutation

Edit mutations are sub-dispatched inside `editorMutate`:

| Step | File | Action |
|---|---|---|
| 1 | `host/dispatch.rs` | `edit_*()` function |
| 2 | `host/ops/editor.rs` | Match arm in `do_editor_mutate` |
| 3 | `protocol/codec.dart` | Param encoder if needed |
| 4 | `shared_bridge.dart` | `_mutate('opName', params)` on editor handle |
| 5 | `ops/pdf_editor.dart` | Public method |
| 6 | Tests | Core + stress |

---

## S5 — Rebuild WASM

```sh
make build-wasm
ls -lh web_assets/pdf_manipulator_engine*
git add web_assets/
```

---

## S5b — Measure sizes

`make shake-audit` is the single builder/measurer for every size claim;
`make verify-readme-sizes` (chained onto it, also standalone) reads each
README number in its own place (its table cell, its capability row, its
sentence) against the record in `tool/.shake_sizes.json` and the wasm in
`web_assets/`. It measures on the Rust in `tool/versions.env`.

```sh
make shake-audit                        # native full + core, symbols, probes
SHAKE_AUDIT_WASM=1 make shake-audit     # + core-only wasm raw/gzipped
SHAKE_AUDIT_CAPS=1 make shake-audit     # + per-capability costs (5 builds)
make verify-readme-sizes                # README numbers vs the record
make sizes-gate                         # all of the above, strict: no number unmeasured
make sizes-part-<part>                  # one part: guarantee, size-full, size-core,
                                        #   wasm, cap-<render|signatures|pdfa|extract|office>
```

The Sizes workflow runs each part on its own macOS arm64 runner, the
platform the README quotes, then merges the records and runs
`make sizes-verify`. It runs on every PR to `dev` that touches the engine, the hook,
the build config or the README, weekly, and on demand. When it is red, take
the measured numbers from its `shake-sizes` artifact into the README. The
README's size table and capability costs come from these modes. Sizes are quoted
in decimal MB (1 MB = 1,000,000 bytes).

**Measurement method — trust only the linker map.** For per-module byte
attribution use `RUSTFLAGS="-C link-arg=-Wl,-map,<file>"` on a forced
relink and aggregate the map's per-symbol sizes. cargo-bloat builds its
own differently-configured artifact, and Mach-O `nm` has no symbol sizes
(address-delta guesses fabricate numbers — a "925 KB table" once measured
that way was really 19 KB of source). Never edit `tool/shake_audit.sh`
while an audit is running: bash re-reads the file by offset.

---

## S6 — Release

### Branch model

The two-branch model (`dev` prereleases, `prod` stable) and the
squash-vs-merge-commit rule are the shared model. See
whuppi/ci/docs/ARCHITECTURE.md "The versioned-release model + the stamping
rule". The pdf-specific promotion steps are in `### Prerelease` / `### Stable
release` below.

### The rules

- **NEVER push directly to `dev` or `prod`.** Every change goes through
  a PR. No exceptions.
- **NEVER force-push protected branches** unless syncing prod to dev
  after a divergence (and only with the documented procedure below).
- **NEVER run destructive git commands** (`reset --hard`, `clean -fd`,
  `stash drop`, `gh pr close --delete-branch`) without explicit
  permission.

### Changelog files

`CHANGELOG.md` (stable, on `prod`) and `CHANGELOG.pre.md` (prerelease, on
`dev`), the `## X.Y.Z` heading convention, and the pubspec-stays-`0.0.0`
stamping rule are the shared model. See whuppi/ci/docs/ARCHITECTURE.md "The
versioned-release model + the stamping rule".

### The release pipeline

The gate → discover → compile → upload → package → accept → verdict →
publish orchestration (changelog
gate, version discovery, the approval-gate pause, `pub publish`, version-level
concurrency, idempotent reruns) is the shared release engine. See
whuppi/ci/docs/ARCHITECTURE.md "The release surface".

What pdf's release adds on top:

- **Native compile matrix** — the compile step checks out the tag and builds
  all 6 platforms in parallel.
- **Submodule deregistration** — discover deregisters the vendored submodules
  so the tag ships raw vendor source.
- **Asset hashes into the tag** — after upload, `--update-tag-hashes` writes
  the binary hashes back into the tag, so `git: ref: <tag>` users get verified
  binary downloads.
- **What ships is consumed as shipped** — `tool/release_assets.tsv` lists
  every file of a release with the ask it answers. `package` makes the pub
  archive once; `accept` builds an app from it on each target with no Rust
  (`make accept ROW=...`, the header of `tool/accept.dart`), and every file a
  build asks for must be downloaded; `verdict` holds the receipts of all rows
  to the table; `publish` uploads that very archive, its sha256 checked,
  and builds none of its own.
  A new or renamed file starts in the table, and `test/hook/release_assets_test.dart`
  holds the hook, `tool/compile.dart` and `build.json` to it.
- **What the accept rows prove** — the Android, iOS, macOS, Linux x64, Windows
  x64 and web rows run a Flutter build of the example, and the desktop and web
  ones also launch it. The Linux x64 on Ubuntu 20.04, Linux arm64 and Windows
  arm64 rows run only a small Dart program that writes and reads a document:
  the released library loads and answers there. They run no Flutter build and
  no part of the suite, so [SUPPORT.md](SUPPORT.md) gets no cell from them.

### Prerelease

```
1. Add ## X.Y.Z-dev.N at top of CHANGELOG.pre.md
2. PR to dev → squash and merge
3. (automatic) gate → discover → compile → upload → package → accept → verdict
4. (manual) approve "publish" environment → pub.dev
```

### Stable release

```
1. Add ## X.Y.Z at top of CHANGELOG.md, and run `make fuel-anchor` so
   every fuel total's anchor is the released total (one reviewed diff of
   tool/fuelprobe/totals.tsv in the same PR)
2. PR to dev → squash and merge (dev ignores stable changelog — no release triggered)
3. PR from dev → prod: it shows out-of-date → Update branch (merge, NOT rebase)
4. PR from dev → prod → create a merge commit (NOT squash, NOT rebase)
5. (automatic) gate → discover → compile → upload → package → accept → verdict
6. (manual) approve "publish" environment → pub.dev
```

Step 3 is normal at every release. The previous promotion's merge commit is
on prod only, so prod is one commit ahead of dev, and prod requires an
up-to-date branch. Update branch merges that commit into dev; it changes no
file. The merge button of the dev → prod PR defaults to "Squash and merge":
pick "Create a merge commit", or merge with `gh pr merge --merge`.

### Manual re-trigger

If a release needs re-triggering (e.g. after a fix to the pipeline):

```sh
# Must use --ref to run on the correct branch
gh workflow run "Release" --repo whuppi/pdf_manipulator --ref dev --field branch=dev
gh workflow run "Release" --repo whuppi/pdf_manipulator --ref prod --field branch=prod
```

`--ref` controls which branch the workflow runs ON. `--field branch`
is the input the script reads. Both must match. Without `--ref`, the
workflow runs on the default branch regardless of the input.

### Delete and recreate a release

When a release needs to be rebuilt (broken binaries, missing assets):

```sh
gh release delete vX.Y.Z --repo whuppi/pdf_manipulator --yes
git push origin --delete refs/tags/vX.Y.Z
gh workflow run "Release" --repo whuppi/pdf_manipulator --ref <branch> --field branch=<branch>
```

### Syncing prod to dev (after divergence)

If prod diverges from dev (e.g. an accidental squash merge on a promotion
PR), force-sync it. The rulesets on `prod` refuse a force push and let the
repository admin role bypass them, so an admin runs:

```sh
git push origin dev:prod --force-with-lease
```

The rulesets are the ones `tool/ci/print_ruleset.sh` prints from this tree
(`bash tool/ci_tool.sh tool/ci/print_ruleset.sh . dev prod`), one for each
branch; the reviews they ask for are in `.github/reviews.yml`. See [whuppi/ci
docs/ARCHITECTURE.md](https://github.com/whuppi/ci/blob/v16.1.1/docs/ARCHITECTURE.md),
"Merge rules".

### Failure recovery

| Failure | Fix |
|---|---|
| Compile failed (infra) | Rerun via workflow_dispatch (idempotent) |
| Compile failed (code bug) | Fix on dev via PR, bump prerelease version |
| Upload failed | Rerun — clobber overwrites |
| Accept or verdict failed on the runner itself | Rerun the failed jobs |
| Accept or verdict failed on a file (missing, wrong, compiled) | Nothing is on pub.dev. Do not move the tag: note the reason in the release, fix on dev and release the next version |
| Publish failed | Rerun — approval gate shows again |
| Tag exists but no Release | Rerun via workflow_dispatch |
| Wrong release notes | Delete release + tag, re-trigger |

### CI workflows

See whuppi/ci/docs/ARCHITECTURE.md for the shared workflow mechanics (capability
model, runner model, reusable workflows). The pdf-local workflow table is in
ARCHITECTURE.md "CI/CD architecture".

### Git hooks

| Hook | Enforces |
|---|---|
| `commit-msg` | Conventional Commits format, blocks merge commits |
| `pre-commit` | Rejects `git add -f` of gitignored files |

### CODEOWNERS

| Path | Owner |
|---|---|
| `*` (default — everything else) | `@whuppi/pdf-manipulator-maintainers` |
| `CHANGELOG.md`, `CHANGELOG.pre.md` | `@chaudharydeepanshu` |
| `pubspec.yaml` | `@chaudharydeepanshu` |
| `.github/`, `.githooks/` | `@chaudharydeepanshu` |

Last match wins (gitignore semantics): the release/config paths override the default-team rule.

---

## S7 — Verify our-code warnings

`make analyze` includes a Rust warning check for both vendored crates:

1. Runs `cargo check` with all features (same set as CI release builds)
2. Uses `--message-format=json` to get warnings even from cached builds
3. Derives the upstream base tag from the branch name automatically
   (`pdf_manipulator/0.3.78-patches` → `v0.3.78`). No hardcoded tag —
   renaming the branch in S1 step 4 is all that's needed.
4. Diffs against the base tag to find lines we changed
5. Fails if any warning falls inside our changed lines

Checks `vendor/pdf_oxide`, `vendor/office_oxide`, `vendor/tiny_skia` and
`vendor/ttf_parser`.

```sh
make analyze
```

If the Rust check fails, it prints the exact file:line and warning.
Fix them before committing.

The feature set lives once in `build.json` (`features.native` /
`features.wasm`); `tool/compile.dart`, the build hook, `make analyze`,
and `make test-rust` all read it, so the built, analyzed, and tested
feature sets can't drift apart.

### Common warning types and fixes

| Warning | Cause | Fix |
|---|---|---|
| `missing documentation for a …` | Public item without `///` doc | Add a one-line `///` comment |
| `unused import: X` | Patch removed usages but kept the import | Remove `X` from the `use` line |
| `unused variable: x` | Param unused behind a `#[cfg]` gate | Prefix with underscore: `_x` |
| `variable does not need to be mutable` | `let mut x` but `x` never mutated in this cfg | Restructure into per-cfg blocks, or remove `mut` |
| `type X is more private than item Y` | `pub` fn takes `pub(crate)` args | Narrow the fn to `pub(crate)`, or widen the arg type |
| `function X is never used` | Patch replaced callers with a new variant | Prefix with underscore: `_fn_name` |
| `unused Result that must be used` | `.write_all(…)` without `?` | Add `?` to propagate the error |

The warning check above runs at the full feature set only.
`make check-keep-sets` checks errors at every keep-set; it does not
check warnings at reduced sets.

---

## S8 — Preview changelog before pub.dev publish

The filtered changelog is printed to CI logs in the "Preview pub.dev
changelog" step of the upload-assets job — right before the publish
approval gate. Open the workflow run, expand that step, and review
the full changelog that will be published.

To preview locally, run the same mode the package job runs, the job whose
archive publish uploads. `release.sh`
lives in the shared [whuppi/ci](https://github.com/whuppi/ci) repo, not
this one — CI reaches it through the `release-tool` action, and locally
`tool/ci_tool.sh` runs it from the release the workflows pin. Run from this
package's root, and set `GITHUB_REPOSITORY` — the script requires it while
loading, whichever mode you ask for, and exits without it. Some modes want
more: `--check-versions` also needs `BRANCH` (`dev` or `prod`, picking the
mode it checks). `--help` lists every mode.

```sh
GITHUB_REPOSITORY=whuppi/pdf_manipulator \
  bash tool/ci_tool.sh tool/ci/release.sh --stamp-changelog vX.Y.Z
cat CHANGELOG.md
git checkout CHANGELOG.md   # restore
```

---

## S9 — Add a test fixture

1. Add a `FixtureSpec` to `test/fixtures/catalog.dart` — name, why,
   declared truths, and a dart-pdf builder (the independent producer;
   never this package's own builder — the foreign-diet rule in
   ARCHITECTURE.md's testing section).
2. `make fixtures` (test targets run it automatically; the stamp
   regenerates everything because the catalog changed).
3. Import `test/fixtures/generated/fixtures.dart` and assert against
   the emitted `f<Name>Truth` constants.

Fixtures that no cross-platform library can produce (e.g. encrypted)
are generated ONCE externally and committed under
`test/fixtures/third_party/` with full provenance in the file header
(see `tp_encrypted.dart`). Deliberately broken byte sequences are
hand-authored in `test/fixtures/handwritten.dart`.

---

## S10 — Take fixes from other forks

Other people fork the engines we vendor and fix bugs upstream has not
taken yet. Our fork usually has the same bugs. Read their work before a
release and with every S1, and port what applies.

### 1. List the forks that changed something

```sh
for r in yfedoseev/pdf_oxide yfedoseev/office_oxide linebender/tiny-skia harfbuzz/ttf-parser whuppi/pdf_manipulator; do
  def=$(gh api repos/$r -q .default_branch); echo "=== $r"
  gh api --paginate "repos/$r/forks?per_page=100" \
    -q '.[]|select(.pushed_at > .created_at)|"\(.full_name) \(.default_branch)"' |
  while read f b; do
    c=$(gh api "repos/$r/compare/$def...${f%%/*}:$b" -q '"\(.ahead_by) \(.behind_by)"' 2>/dev/null) || continue
    [ "${c%% *}" != 0 ] && echo "$f [$b] ahead=${c%% *} behind=${c##* }"
  done
done
```

Skip our own forks (`whuppi/*`), and read the commits of the rest:
`gh api "repos/<upstream>/compare/<default>...<owner>:<branch>" -q '.commits[].commit.message'`,
then the diff of each fix under `src/` (`.files[]|.filename, .patch`).
A rename of a repository answers 301; `gh api` follows it.

### 2. Decide each fix

| The fix | Do |
|---|---|
| Our fork has the same code and the same bug | port it (step 3) |
| Upstream took it after our base tag | the next S1 brings it; nothing now |
| The bug is not at our base tag (upstream added it later) | open a task to take the fix with the next S1 past that tag |
| It touches code we replaced or do not ship (bindings, other languages, a feature we rewrote) | skip it |
| A feature, not a fix | open a task if users would want it; never port it unasked |

Prove "our fork has the bug" with a test before porting; a reading of the
code is not enough, since our patches may already cover it.

### 3. Port it as an S2 patch

- The change goes between `pdf_manipulator patch` markers (S2), in our
  own words and our code style, never a copied commit.
- The test fails on our fork before the patch and passes after it. Prefer
  a Dart battery test on a hand-written fixture (S9); a Rust test only
  where the fork-test rules of S2 allow one.
- Credit the fork in the commit body, `Same fix as <owner>/<repo>@<sha>`,
  never in a code comment.
- A user-visible fix gets a `Fixed` bullet in `CHANGELOG.pre.md`, the
  symptom first, as for any fix.
- Forks of this package (`whuppi/pdf_manipulator`'s forks) are read the
  same way; their fixes are ported into `lib/` or the engine, with the
  same test and credit.

---

## S11 — The engine's work changed

`make test-fuel` compares each op's total fuel with
`tool/fuelprobe/totals.tsv`: exactly on x86_64-unknown-linux-gnu (CI),
within 0.5% elsewhere, and never 10% past the release anchor. A failure
names the op and the change. Run `make test-fuel` after every engine merge,
since `make check` does not hold it.

1. **Decide whether the change is meant.** A patch that makes an op do
   more work for a reason (a new check, a fix that reads more) moves its
   total; a total that moved with no reason is a regression to find:
   `FUELPROBE_SAMPLE=<milliseconds>` makes the host sample the engine's
   stack whenever the guest has not polled for that long
   (`tool/fuelprobe/host/src/main.rs`).
2. **Rebaseline from CI's triple, never from a Mac.** Push; CI's
   *Cancel fuel wall* job fails and uploads what it measured. Then
   `make fuel-totals-from-ci RUN=<run id>` (on x86_64 Linux,
   `make fuel-totals` writes it in place).
3. **Commit the totals with the change**, so the diff of each moved op is
   reviewed beside the code that moved it.

A bump of `RUST_VERSION`, of `FUELPROBE_HOST_RUST_VERSION` or of wasmtime
in `tool/fuelprobe/host/Cargo.toml` changes every total: rebaseline in the
same PR. The release sets the anchors (S6, `make fuel-anchor`).

---

## Disk: the build target and worktrees

One tree's gate fills the vendored crates' cargo `target/` dirs with about
24 GB: the Rust test build is the bulk (about 21 GB of test binaries), the
48 keep-set builds add 1.4 GB, and the wasm build, `office_oxide`,
`tiny_skia` and `target/memprobe` the rest. Budget 25 GB per tree. Four
mechanisms keep it there, so it does not grow with every run:

| What | How |
|---|---|
| `make prune-target` | Removes every `incremental` folder and every file untouched for `PRUNE_DAYS` days (default 2) from the four target dirs. `make test-rust` and `make check-keep-sets` run it when they end, pass or fail. A reused artifact older than that is rebuilt next time: it costs time, never a wrong result. |
| keep-sets | `tool/check_keep_sets.sh` builds into `vendor/pdf_oxide/target/keep-sets`, apart from the test build, and removes that dir's incremental caches and every file older than its run when it ends. |
| `memprobe` | Its temp folder is removed when the run ends, however it ends (error, panic, SIGINT, SIGTERM, SIGHUP); a SIGKILLed run's folder is removed by the next run. |
| Browser leftovers | Each `make test-ops-*` web target runs `tool/clean_browser_leftovers.dart`, which removes what killed Chrome launches left behind, on any OS: the `org.chromium.Chromium.scoped_dir.*` profile folders in the system temp dir and, on macOS, the app-bundle copies in `com.google.Chrome.code_sign_clone/`. It runs only when no Chrome runs, so every one it finds is a leftover. |

### A worktree that does not cost another 25 GB

Do not share one `CARGO_TARGET_DIR` between worktrees. Cargo keys a
dependency's artifacts without the path, so a second worktree reuses the
crates.io dependencies (321 crates, about 1 GB). But the four vendored
crates are path packages: the second worktree rebuilds them and their test
binaries into the same dir beside the first worktree's, and switching back
recompiled one crate again. Measured: a second worktree's full test build in
a shared dir grew it from 24.1 GB to 41.7 GB, 17.7 GB against about 21 GB in its
own dir, so sharing saves 3.5 GB and no build time; for `pdf_oxide`'s library
alone, a cold build of the dependencies took 63 to 139 s and the second
worktree's path crates alone took 103 s.

What the numbers support is bounding each worktree and keeping one at a time:

1. Make the worktree, then give each submodule a worktree of its own at the
   commit the package pins (a plain `git worktree add` leaves `vendor/*`
   empty):
   `git -C <main>/vendor/pdf_oxide worktree add --detach <wt>/vendor/pdf_oxide "$(git -C <main> rev-parse HEAD:vendor/pdf_oxide)"`,
   the same for `office_oxide`, `tiny_skia` and `ttf_parser`.
2. Run the gates in the worktree; `make test-rust` and `make check-keep-sets`
   leave the target pruned.
3. When the worktree's work is done, run `make clean` in it: that frees its
   whole target. Removing the worktree's folder frees it too.

---

## Troubleshooting

| Symptom | Check |
|---|---|
| Build hook fails on consumer machine | Binary missing for target — check GitHub Release assets |
| WASM test fails | Rebuild: `make build-wasm` |
| Native passes, web fails | bridge_api.rs WASM path missing the op |
| wire_sync_test fails | EngineOp or PageOp without a matching op unit or arm under `host/ops/` |
| "Handle not found" | Handle disposed or never opened |
| "Symbol not found" at runtime | Binary older than source — rebuild |
| `make verify-android` fails without Rust | Hook tries compile → `cargo` not found → error with install URL |
| First web build takes minutes at "bindgen + optimize" | One-time: cargo builds `bindgen_runner` (binaryen compiles from source); cached afterwards |
| `make verify-linux` fails without GTK | Makefile errors with `apt-get install` command (dev) or auto-installs (CI) |
| `flutter build --release` fails but debug works | Build hook routes differently in release — check `hook/link.dart` exists |
| Google Play rejects APK "16 KB page size" | Rust cdylib needs `-Wl,-z,max-page-size=16384` in `build.rs`. Cargo doesn't inherit NDK's 16 KB default. Any new Rust crate producing a cdylib for Android needs this. See `vendor/pdf_oxide/build.rs`. |

---
