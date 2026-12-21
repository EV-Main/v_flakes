# Changelog

## Unreleased

- pre-commit: its hooks (pre-commit, pre-merge-commit, prepare-commit-msg, commit-msg, pre-push) run over the index alone, checked out in `<git dir>/v_flakes-hook-tree` (a worktree kept between commits, so builds there stay warm), instead of pre-commit stashing the checkout's unstaged edits for the run: in a checkout several agents share, a failing hook or a restore conflicting with a formatter no longer takes theirs away. The hooks' fixes come back as a diff: into the index on success, and into each working file it applies to cleanly; a fix to what is staged that overlaps the file's unstaged edits fails the commit and names the file, changing nothing. The tree links the checkout's ignored `node_modules/`, `.pre-commit-config.yaml`, and the ignored path dependencies its staged `Cargo.toml`s name (a generated `.tb-client`: cargo resolves none of the workspace without them); `run`'s shellHook (the re-exported `pre-commit-hooks`) puts the line sending them there into each. `custom.sh` steps run in the tree too; the detached GitHub sync still runs in the checkout.

- pre-commit: `lock_sources` no longer panics on a path package whose name and version a registry or git crate shares (`cargo pkgid` is ambiguous; the lock block has no source, so the `path+file://` candidate is taken).

- `rs { repoFiles = false; }`: for an upstream project's checkout, whose tracked files are its own. The shell writes none of them (rustfmt.toml, clippy, sort-derives, lints, pins, build.rs, deny, the cargo config merge); the generated cargo config (rustflags, split-debuginfo) goes into the git-excluded `.cargo/local.toml` beside the wrapper, so its compiles key like the fleet's in kache. The repo's `.cargo/config.toml` has to `include = [{ path = "local.toml", optional = true }]`; the shell refuses to start without it.

- `py { withPackages = ps: [ ps.manim ]; }`: nix-built packages, for what uv can't install (native libs, LaTeX). `py.python` is then that env, so a nix build off it has them; the shell writes `_v_flakes.pth` into the venv, pointing at the env's site-packages.

- **container: identity is derived, not named.** `container.implement { pkgs, containers }` takes no `pname`; its `packages` are `container` / `container-<key>` and its contracts carry no name. `container.identify { owner, repo } containers` gives each contract its `name` (`<repo>`, or `<repo>-<key>`, lowercased), `group` (the owner, lowercased), `ref` (`ghcr.io/<group>/<name>`) and `policy` (`<group>-<k8sName name>`, for objects wider than a namespace). release-container.yml pushes to that same path from `GITHUB_REPOSITORY`; `containerRelease.registry` is gone. `fluxContainers` and `container.build` are removed.
- container: every spec states `secretEnv = { <KEY> = "required" | "optional"; }` (`{ }` for none): every key of its Secret the process reads, as env or as a mounted file. The contract holds it for the cluster to check its rendered Secret against.

- `typ { lang = "en"; }`: the language of `main`. Every `<stem>.<code>.typ` beside `main` is a translation built with it, and each language's outputs are `output.<code>.<ext>`; translations without `lang` fail evaluation. `typ.langs` lists them, `lang` first. release-typst.yml attaches every `output.*` as `<repo>.*` and deploys each language's HTML under `<code>/`, the root redirecting to `lang`'s.

- `github { typRelease = { package; prebuilt; }; }`: release-typst.yml builds `.#<package>` (default `default`) instead of always `.#default`. `prebuilt` packages are substituted with `--max-jobs 0`, never built (the job fails when the cache lacks them), and merged into the Pages site root; `publish` builds and pushes them to valeratrades.cachix before tagging (`utils/publish.nix` takes `before`).

- `rs`: cargo outside the devshell fails: `.cargo/local.toml`'s `rustc-wrapper` refuses to run, and the shell exports the real one (kache, sccache or none) as `RUSTC_WRAPPER`, keeping one already set. Its builds used another rustc, flags and env, so they shared nothing with the shell's in kache or `target/`. Anything that has to run cargo from outside sets `RUSTC_WRAPPER` itself (empty for none); rust-analyzer needs it passed in from the shell's env.

- `cpublish`: `.cargo/local.toml` is moved aside while `cargo release` runs. diet's `.cargo/*` include caught it, and cargo refuses to publish a git-ignored file it packages.

- `rs { pinDeps = true; }`: shell entry writes the requirements in `pins/Cargo.toml` (one per crate, plain strings, bumpable with crates.nvim / `cargo upgrade`) into the root and member manifests, over each registry dep's `version`; features, comments and `workspace = true` / path / git deps are kept. Each rewritten entry prints a `v_flakes pins:` line. `Cargo.lock` is left to cargo. `pinDeps = { exclude = [ "jiff" ]; }` leaves the named crates' requirements to the repo; naming a crate that isn't pinned fails. Default `false`.

- `x86_64-freebsd` is in the re-exported `flake-utils.lib.eachDefaultSystem`, so consumers' devShells evaluate there (with `pre-commit-hooks.lib.x86_64-freebsd`). nixpkgs can't bootstrap GHC on FreeBSD, so `pre-commit` builds without its tests and `yq-go` without its man page there; the nightly has no cranelift and `qlty` is a stub that fails when run. cache.nixos.org builds nothing for FreeBSD: a first shell builds the stdenv from source. Linux and darwin derivations are unchanged.

- `rs`: `rustc-wrapper` moved out of the committed `.cargo/config.toml` into `.cargo/local.toml`, which the shell writes, git excludes, and `config.toml` includes optionally. A clone built without the shell failed with "kache not found" on any machine without it. Where kache isn't installed and has no upstream release (FreeBSD), the wrapper is `sccache` if on PATH, else none. Consumer packages no longer need `RUSTC_WRAPPER = ""`.

- CI: the badge gist write is `continue-on-error`. A rate-limited gist API failed the release job before its binary upload.

- pre-commit: `cargo autoinherit` is a patched build passed in by store path (`tools/cargo_autoinherit.nix`), no longer whatever is on PATH. Upstream merged a member's `default-features = false` into a workspace entry that keeps the defaults and rewrote the member to `workspace = true`, silently turning the defaults back on; such a dep is now left as the member wrote it.

- `code-duplication` takes `args.excludePatterns` (qlty globs): files alike by nature, as a translation of another. Its run starts from a fresh `qlty init`, as CI's does, rather than from whatever `.qlty/qlty.toml` a checkout kept.

- **Particles: one registry of checks** (`github/particles`). A check is a particle by being listed in `jobs.errors` or `jobs.warnings`; that makes it part of `nix run .#test` (added to every flake built through v_flakes' flake-utils / flake-parts), a job of that section's workflow, and a count in its README badge. Custom ones are `{ name; program; }` or `{ name; builds = <derivations>; }`; v_flakes' own keep their names (`rust-tests`, `{ name = "rust-doc"; args.package = …; }`). Non-Rust-toolchain particles share one CI job per section (`nix run .#test -- --severity <s> --serial …`); the rust ones keep their jobs (matrix, pre_ci, rust-cache). Each section's `report` job writes `<repo>-errors.json` / `-warnings.json` to the badge gist on the default branch: `✓ 3m 12s` or `✗ 2/7 · 3m 12s`, time the sum of the particles' own seconds.
  - Removed: the `flake-app` and `js-tests` job kinds (a custom particle each), `hookPre`, `v_flakes.workflows`, `v_flakes.js-local` (in the `js` module's shell now).
  - `tokei` is a Rust default (it measures Rust comments), no longer a shared one; outside a Rust repo it fails saying so. `jobs.<section>.exclude` naming no default of the section throws.
  - readme_fw `ci`: the two gist badges, which render for private repos too.
- **`js` rewritten for npm** (the pnpm/corepack one and its `preCommit.visual` pre-commit step are gone): `v_flakes.js { inherit pkgs; packages = [ "frontend" "ts/*" ]; rootDir = ./.; }` gives `nodejs` and `js-local` to the shell, and per package the particles `<p>-typecheck`, `<p>-test` (errors) and `<p>-lint` (warnings), each `npm run`ning that script after `npm ci` where node_modules is absent. `js.playwright { name; package; config; env; run; }` is a particle running nixpkgs' playwright with its pinned browsers.  `js.script <package> <script>` makes any other script of a package a particle.

- `rs { cranelift = true; }` (the default) now does something: the shell exports `RUSTC_WORKSPACE_WRAPPER` (`langs/rs/cranelift-wrapper.sh`), which compiles workspace members with cranelift for the host target at opt-level 0. Deps, wasm32 and optimized builds stay on LLVM; a toolchain without the component passes through. On site_conductor a workspace rebuild after an edit went 205-475s → 50-140s; its 257 tests pass on it. The unused `[profile.rust] codegen-backend = "cranelift"` is gone.

- `rs`: the devshell uses the machine's `kache` (the daemon's) when one is on PATH, and the pinned `tools/kache.nix` only where none is. A devshell pinning its own split versions on every kache bump: 2.0.0 clients against a 2.1.1 daemon failed requests and held the index locked.

- `rs`: `repository` in the root `Cargo.toml` is written from `origin` on shell entry, as README links are: `[package]`, and `[workspace.package]` for a workspace (a root `repository.workspace = true` is kept). No GitHub `origin`, no change. Members still opt in with `repository.workspace = true`.

- pre-commit: a commit that adds a second integration test binary to a crate (`tests/*.rs`, `tests/<dir>/main.rs`) fails; crates already split get a warning. Each is its own executable, relinked on every change to the crate: move them into `tests/it/main.rs` with a `mod` per file. `autotests = false` opts a crate out.

- pre-commit: the file walks behind `sort-derives` and the manifest checks skip `target/` and dot-dirs, so main's hook no longer rewrites sources in `.claude/worktrees/` checkouts or in `target/`.

- `kache` 2.1.1: shares entries across terminal and piped builds, `dev`-derived profiles (`test`) and more worktree layouts; follows linked-worktree Git paths in build-script keys.

- `rs` build.rs `git_version` reruns on this checkout's `HEAD` and `logs/HEAD`, not on the shared `refs/`: a commit in one worktree no longer reruns every other checkout's build script and rebuilds its package.

- `rs` `.cargo/config.toml`: `[profile.dev] split-debuginfo = "unpacked"`, so DWARF stays in per-crate `.dwo` files instead of being copied into every test binary.

- **`js-local`** (`v_flakes.js-local { inherit pkgs; }`, and in the `js` module's shell): copies each package the gitignored `_.js-local.json` maps to a local checkout over its installed copy, `package.json` and built `files`. The JS counterpart of a path `[patch]`; wired as a guarded `postinstall`. See the skill's "Developing against another repo we own".

- **`rs` shellHook exports `DYLD_FALLBACK_LIBRARY_PATH=<toolchain>/lib` on macOS**, so rust-lld and proc-macro linking find `libLLVM.dylib`. A fallback (not `DYLD_LIBRARY_PATH`) leaves Nix's clang untouched. Consumers can drop their own copy.

- **`github` writes `.github/actions/nix-env/action.yml`** whenever `enable = true`: the generated workflows' Nix install and `cache`, as one composite step for hand-written workflows. `with: { rust-cache: <key> }` adds Swatinem/rust-cache keyed on the dev shell's rustc, with `RUSTC_WRAPPER` unset. With `cache.cachix` it pulls only, keeping what the job builds in the lean cache; `cachix-auth-token: ${{ secrets.CACHIX_AUTH_TOKEN }}` makes it push instead (a composite action has no `secrets` context).

- **`github { visualBaselines = { dir; render; gate ? null; paths ? null; rustCache ? null; }; }`** writes `visual-baselines.yml`: renders the baselines under `dir` on PRs, uploads them as `visual-snapshots`, and fails when `gate` does (or, with no `gate`, when the render changed anything under `dir`). Contract in `github/description.md`.

- `cache.nix` lean mode saves on the default branch only; other refs restore its cache. The key is scoped to `hashFiles('flake.lock')`, so a lock bump starts a fresh cache instead of carrying every old toolchain. `cacheStep` / `cacheRestoreStep` / `cacheSaveStep` are one `cacheSteps` list.

- `rs` lints: `[lints.clippy]` (or `[workspace.lints.clippy]`) gets `integer_division = "warn"` and `if_not_else = "warn"`. Unlike `rust`/`cargo`, the table stays the consumer's: a key it already sets, eg `if_not_else = "allow"`, is kept.

- `files.licenses.fsl_mit { licensor = "..."; }`: FSL-1.1-MIT (no competing use; each version turns MIT 2 years after release). The notice is `Copyright <licensor>`, without the year.

- `files.licenses.mit`: MIT, holder line `Copyright (c) the contributors`.

- `kache` (`tools/kache.nix`, so every `rs` devShell and `packages.kache`) is upstream's release binary instead of a source build. The source build ran kache's ~2000-test suite on every store miss: ~38 min of each CI job that enters a devShell, and again locally on every pin bump. Same version (2.0.0), same `bin/` + `shims/` layout.

- `github` rust jobs: `Swatinem/rust-cache` in tests, clippy, doc and miri. The tests job's `build` badge now times the workspace build over cached dependencies, not a build from scratch.

- `readme_fw`: `contributing` (URL, or a path inside `rootDir`) links the contribution process in the footer. Defaults to <https://github.com/EV-Main/.github/blob/main/code/conventions/git>.

- `readme_fw` footer is a "Links for devs" list: architecture, [style](https://github.com/EV-Main/.github/blob/main/code/STYLE.md), [conventions](https://github.com/EV-Main/.github/tree/main/code/conventions), contributing. Style and conventions replace `valeratrades/.github` best practices and Tiger Style.

- `rs` `cpublish` applies `cargo diet -r` itself and commits `Cargo.toml` (`chore: cargo diet`) when the include changed, instead of refusing. It shows the manifest diff and asks before committing; `-y` / `--yes` accepts, and a refusal restores `Cargo.toml` and exits. The old gate read diet's text diff, so diet's one-line `include` against the pre-commit `cargo sort`'s multi-line one blocked every release even after `cargo diet -r` was run and committed. The comparison is now made after `cargo sort --grouped`. A `Cargo.toml` with uncommitted changes stops it.

- `git` md-embed hook: no longer fails in a repo where no md has an `<!-- embed path -->` line.

- `github`: the pre-commit tracey step was a no-op: it looked for `.config/tracey/config.kdl` and ran `tracey --check`, neither of which tracey 1.x has. It now runs on `.config/tracey/config.styx`: `tracey pre-commit` (a staged rule whose text changed without a version bump fails the commit), then `tracey query validate`, failing on any error it reports.

- `rs` lints: `stable_features = "allow"` joins the default `[lints.rust]`, so a `#![feature(..)]` the CI nightly has since stabilized is not an error under `-Dwarnings`.

- **`github { skills = { }; }`** writes `skills.yml` for a repo shipping agent skills: `skargo check` on PRs, `skargo publish` (pushes each pending `<name>--v<version>` tag) on main, and `claude plugin validate --strict` when `.claude-plugin/marketplace.json` exists. skargo runs from the EV-Main/skills rev in `pins/skargo.nix`; `skills.skargo` overrides the flake ref (the skills repo passes `"."`). The v_flakes skill is now `v-flakes` in `docs/skill/`, and `readme_fw`'s is `readme-fw`, both versioned and published this way; register them in a `skargo.toml` instead of linking the directories by hand.

- **`nix run` is `cargo run` in the project's own checkout**: the re-exported `flake-utils` / `flake-parts` give a flake whose `packages.default` is a `buildRustPackage` an `apps.default` (`utils/cargo-run.nix`), unless it defines one. When `cargo metadata` from the current directory lists the package, it `cargo run`s it on the working tree with the `cargo` on `PATH`, sharing `target/` with `cargo run`, uncommitted changes included, dev profile. Anywhere else it runs the nix build, built only then. A checkout of the package at any revision counts as its own, so `nix run github:<owner>/<repo>` from inside a clone runs the clone.

- **`nix run .#help` is automatic**: the re-exported `flake-utils` (`eachSystem` / `eachDefaultSystem`) and `flake-parts` (`mkFlake`) add an `apps.help` to every flake built through them, unless it defines `apps.help` or `packages.help` itself. `utils.help { inherit pkgs self system; }` without `about` is now redundant; keep the call only to set `about`. Packages that fail to evaluate (devenv's `container-*` without nix2container) are left out of the listing.

- **`github { npmRelease = { scope; packagesDir; }; }`** writes `release-npm.yml`: a pushed `@<scope>/<pkg>-v<version>` tag publishes `<packagesDir>/<pkg>` through npm trusted publishing (OIDC), no token and no 2FA, building the package's `file:` dependencies first. npm accepts it only once the package's trusted publisher on npmjs.com names the repo and `release-npm.yml`, and the package's `repository.url` names the same repo. npm sets that up per package only, never per scope, and only for a package already on the registry: the dev shell's `npm-trust` links every package not yet publishing from CI, publishing a new one from the shell first, all under one 2FA approval; a CI run npm refuses points to it.

- `github`: every generated workflow's bash `run` steps go through `bash -n` when the YAML is built, so a script that doesn't parse fails shell entry instead of CI. This caught the YAML emitter in the 7a6522c nixpkgs folding the sort-derives message's escaped backtick into ``\ ` ``, which broke the Sorted Derives job in every consumer. The sort scripts' messages now use single quotes, with no backslashes left to fold.

- **`rs { webUnstable ? false; }`**: `--cfg web_sys_unstable_apis` is now opt-in, and when on it applies to the wasm32 target and to the CI jobs that drop `.cargo/config.toml` (Clippy, Documentation, release builds). Before, every repo got it on the native target only: native builds saw web-sys' unstable signatures (`MouseEvent::client_x() -> f64`), while wasm builds and CI saw the stable ones (`-> i32`), so local Clippy flagged casts that CI and wasm need. Off by default because a `--cfg` doesn't reach dependents: a library built with it compiles against an API its crates.io users don't get. Migrate: an app that uses unstable web APIs sets `webUnstable = true`.

- `github`: CI runs once per pushed commit. The default `on` is `push` alone, so a PR no longer re-runs every job for commits its branch push already ran. Clippy and Code Duplication lose their `!= 'pull_request'` skip, which had made them skip PR runs. A fork's PR gets no CI; a repo that takes fork PRs adds `pull_request` to its section's `hooks`.
- `rust`: Clippy, `cargo check` and `cargo test` take `--workspace` (Clippy and check also take `--all-targets`). A bare invocation covered only `default-members`, so other members, and their tests, were never linted or run in CI. Expect new findings in workspaces with `default-members` set.

- `rs`: `.cargo/config.toml` is merged, not rewritten: v_flakes overwrites only the keys it generates (`langs/rs/cargo-config-merge.rs`), and removes the ones a later generation drops, read from the last generated config kept in the stamps dir. Other tables, and other keys inside ours (`[alias]`, `build.jobs`), survive shell entry and get committed like any edit. A git clean filter (`filter.vf-cargo-patch`, attribute in `<commondir>/info/attributes`) strips `[patch.*]` / `[patch]` from the index, so a sibling path override never reaches a commit; `rs { config.patch = …; }` is now an eval error. A hand edit of a generated key is overwritten on the next entry; set it through `rs { config = …; }`. In a checkout with no stamps yet (fresh clone, new worktree, wiped cache), keys an older v_flakes generated but the current one doesn't stay until removed by hand. A local `nix build` from a dirty tree still reads the unfiltered file. A checkout that changes the file drops the local patch, because smudge is identity.

- `github`: new `t:epic` label (`#0b3d91`) — a large implementation scope tracked through sub-issues, too big to call one `t:feature` / `t:enhancement`.
- `github`: label sync (with issue lint and todo-sync) moved off shell entry into the pre-commit hook, still detached. `labelSyncHook` is gone; a repo with its own hook runs `${github.git_ops}/bin/git_ops sync-labels` from it. Label sync now rides on `custom.sh`, so it only runs where that is installed: repos passing a language module, with a git-hooks.nix pre-commit hook.
- `github`: the pre-commit hook is now `github/pre-commit.rs` (`custom.sh` just runs it), in phases of concurrent steps: `[config copy | cargo sort + autoinherit | sort-derives | codestyle install]`, re-stage, codestyle, `[semver-checks | tracey | js visual]`. Each step's output is printed whole when its phase ends. `cargo semver-checks`, `tracey --check`, `codestyle assert` and failing sort/autoinherit runs now fail the commit; before, only an explicit `exit 1` did.

- **`github { enable = true; envrc = { impure ? false; extra ? ""; }; }`** writes `.envrc`: `NIX_CONFIG` (flakes + `accept-flake-config`), then with `envrc.impure = true` a `.direnv/bin/nix` wrapper first on `PATH` that adds `--impure` to every evaluating command (nix drops pure eval for flakes only on the flag, never from config), then `use flake`, then `envrc.extra`. Lines the rewrite drops are printed on shell entry. Migrate: move anything beyond `use flake` into `envrc.extra`; `use flake . --no-pure-eval` becomes `envrc.impure = true`.
- **`files.preCommit { webAssets = { allow ? [ ]; }; }`** — opt-in hook `web-assets-webp`: a raster image (png, jpg, gif, bmp, tiff, avif, ico, heic) committed anywhere in the repo fails the commit unless its repo-relative path is in `allow` (a `/`-suffixed entry covers a directory). For files whose consumers need their format: an apple-touch icon, a favicon, an OG image, visual-regression baselines.
- **`container.toManifests`** mounts an emptyDir at `/tmp` in every container.

- **New `utils.publish`** — the `nix run .#publish -- major|minor|patch [note]` app every container repo was carrying its own copy of. It takes `pkgs` and returns the app record. It tags the next `vX.Y.Z` after the newest *remote* tag (a failed `git fetch --tags` is loud, because a stale tag list reuses a version), makes the tag annotated (with the note when one is given), and pushes that tag by name. `release-container.yml` builds on `v[0-9]+.*`, so the tag is the release. It refuses a dirty tree. No manifest is written: the version lives in the tag alone.

  Migrate: delete the repo's own `publish = pkgs.writeShellApplication { … }` and write
  ```nix
  apps.publish = v_flakes.utils.publish pkgs;
  ```
  Keep the `nix run .#publish` line in the repo's `help`. Copies existed in panel, aquafix, vifnet, review_archive, site, site_conductor, banking and concierge. concierge's copy is not equal to the others: it makes **lightweight** tags (`push --follow-tags` skips them, and they cannot carry a note) and silences fetch errors. Moving it over changes its tags to annotated. lib and social_networks have a different `publish` (cargo-release, a version in `Cargo.toml`). That is `rs`'s `cpublish`, not this one, so leave those two as they are.

- `github`: new `t:refactor` label (`#5319e7`) — behavior stays the same, the code's shape is the deliverable. Sits beside `t:bug`, off the `t:chore` → `t:feature` → `t:enhancement` axis.

- `git_ops sync-labels` todo-sync: only `<comment-leader>TODO<bangs>:` (`//TODO:`, `#TODO!:`, `<!--TODO:` …) becomes an issue. Mentions inside identifiers or prose (`OWNER_TODO:`) and spaced forms (`// TODO:`) are now ignored, and their open `ext:from_todo` issues get closed by the next sync. The leader can come from any language in any file.

- `git_ops sync-labels`: no longer prints a "config drift detected" listing before converging — the same run creates/updates those labels, so on a fresh repo every shell entry read as broken. Failures to create/update/delete still go to stderr.

- `github`: `enable = true` no longer asserts a rust toolchain when the repo passes no language module. The assert covered one thing — the `cargo -Zscript` that installs `custom.sh` into `.git/hooks` — and what that hook runs is guarded by a `Cargo.toml` anyway, so a typst or docs repo was paying a toolchain for a no-op. Pass `rs`/`py`/`tex`/`js` and the assert is unchanged; pass none and `github.shellHook` gives the rest (workflows, `.gitignore`, label sync, conventions) without one. A repo that was reaching for `github.labelSyncHook` alone to dodge the assert can now take `github.shellHook` whole.

- `utils.combine`: the shell hook now warns when the repo defines no `nix run .#help`. Both spellings `nix run` accepts are probed (`apps.<system>.help`, `packages.<system>.help`); the warning prints the `apps.help = { type = "app"; … }` snippet to add. Advisory only — it never aborts the shell, and it is skipped when no `nix` is on PATH. v_flakes itself now answers `nix run .#help`.

- `github`: new `t:feature` label (`#2bd4a0`). `t:chore` → `t:feature` → `t:enhancement` is now one ordered axis — how much of the end result is known when the issue is filed — and the descriptions say so: fully specified / end result known but the work isn't small / a direction whose end shape is decided along the way. `t:question` keeps its name but drops GitHub's stock "Further information is requested" for what it is actually used for: an issue whose deliverable is an answer, not a change — a `t:research` and a `t:decision` in one label. `t:bug` is unchanged. `c:*` still carries what would otherwise be `t:refactor` / `t:perf` / `t:docs`.

- `github`: **Breaking** — `labels.nix` is now the definition of the remote label set, not a subset of it. Any label on the remote that isn't in the config is deleted (in an 8-way pool of `gh label delete`), *unless* an open issue still carries it — those are left alone and reported at the end as an error listing the label and the issues using it, with a non-zero exit. The previous behavior only listed the extras as drift and prompted to delete them when stdin was a tty (i.e. never, from a shell hook). Deletions also strip the label from **closed** issues, so port anything worth keeping into `labels.nix` before the first sync. The error leaves the labels fingerprint unsaved, so the next shell entry retries and keeps nagging; issue lint and TODO sync still run first. If the open-issue list can't be fetched (issues disabled, no network), nothing is deleted.

- every `cargo -Zscript` file is renamed to kebab-case (`append_custom.rs` → `append-custom.rs`, and likewise `bump-crate`, `cargo-merge`, `ensure-binstall-metadata`, `git-ops`, `init-loc-gist`, `pre-ci-sed-deps`, `pyproject-merge`). Cargo takes the bin name from the file stem, so every first build of one printed a `cargo::non_kebab_case_bins` warning into the consumer's shell hook. The `git_ops` command itself is unchanged.

- `git_ops`: new `strip-history` subcommand — retroactively applies the `stripClaudeSignature` commit-msg rule to the whole history, dropping `Co-authored-by: …Claude…` / `Generated with [Claude Code` lines from every commit reachable from a local branch or tag (`git filter-branch --msg-filter`, patterns shared with `files/strip_claude_signature.nix`). Lists the offending commits and asks before rewriting (`--yes` to skip, mandatory when stdin is not a tty); leaves the pre-rewrite refs in `refs/original/`. Remote-tracking refs are deliberately out of scope — force-push after verifying.

- `readme_fw`: the `docs/.readme_assets/assets/` convention for images is now documented (skill + description) and named in the unrecognized-file warning, which previously left every repo to guess where a linked blob was supposed to live.

- `readme_fw`: new `ste` arg (default `false`) — the ASD-STE100 check over `usage` / `installation*` is opt-in. `curl` + `cargo-binstall` are only added to the shell when it is on.

- `readme_fw`: a section source that exists but holds no non-comment content is now treated as the user opting out — the section is dropped from the README instead of rendering empty. Comment syntax is per-extension (`<!-- -->` for md, `//` + `/* */` for typ, `#` for sh). Missing files still get an auto-generated `TODO` (and still render); only emptying one out opts out. Blank installation files also stop counting toward the multi-install `<h3>` layout.
- `utils.combine`: **bugfix** — the Determinate Nix guard probed a bare `nix`, but `nix` is not on the devShell's own PATH (mkShell does not inherit the user profile). It only ever passed on NixOS, where `/run/current-system/sw/bin` leaks in; against a profile-based install `nix config show lazy-trees` produced nothing, which compared unequal to `true` and hard-failed **every** shell — including on machines actually running Determinate Nix with `lazy-trees = true` set. Now searches `$HOME/.nix-profile/bin`, `/nix/var/nix/profiles/default/bin` and `/run/current-system/sw/bin` before judging, and warns (instead of exiting) when no nix can be found at all, since unverifiable is not the same as violated.
- `py`: re-exports `python` — the interpreter it provisions (default `pkgs.python312`, overridable via the `python` arg) is now readable back off the module. Build `packages.default` and any version string off `py.python` / `py.python.pythonVersion` instead of naming `python312` / `"3.12"` in the consumer flake: the devShell and the package can then no longer drift onto different interpreters, and the version moves for the whole fleet from one place here.
- `utils.combine`: **Breaking** — now takes an attrset `{ rust, modules }` instead of a bare module list, and `rust` (the nix rust toolchain, e.g. `rs.rust`) is **required**. combine prepends `${rust}/bin` to PATH before any module hook runs, guaranteeing a working cargo for the custom rust scripts hooks invoke (`append_custom.rs`, `pyproject_merge.rs`, code-duplication, …). No more `rust != null` gates or silent rustup fallback at this layer — provision it or eval fails. Migrate `combine [ rs github readme ]` → `combine { inherit rust; modules = [ rs github readme ]; }`.
- `github`: with `enable = true`, the rust toolchain is now **asserted** (via the `rs` module) rather than silently skipping hook installation when absent — a missing `rs` fails loud at eval. The per-module `export PATH=${rust}/bin` and the `rust != null` gate around the hook install are gone (combine owns PATH now); `append_custom.rs` runs via plain `cargo`.
- `js`: new required `preCommit` arg — once the module is built, `preCommit.visual` (true/false) must be set explicitly (no default). When true, the pre-commit `custom.sh` runs `pnpm test:visual` (playwright), auto-locating the package.json that declares the `test:visual` script (repo root or `./frontend`) and re-staging any snapshot diffs. Drive it via `github { js = <js module>; ... }`.

## v1.6.1

- `rs`: **bugfix** — `binstallHook` no longer prepends `$HOME/.cargo/bin` to `PATH`. Doing so put the rustup shim ahead of the nix-provided cargo; if the active rustup toolchain happened to be broken (e.g. its patchelf'd ELF interpreter pointed at a nix-store glibc that had since been GC'd), every `cargo` invocation in the hook failed with `error: command failed: 'cargo' / No such file or directory`, silently broke the installed-version check, and then the install retry failed for the same reason. Now nix rust is prepended **at the very top** of `rs.shellHook` (covering `lintsHook`, `buildHook`, and `binstallHook` — all of which spawn `cargo` or `rustfmt`) and `~/.cargo/bin` is only appended (so cargo-installed binaries like `tracey`/`v_flakes` stay reachable, but `cargo` itself always resolves to the nix toolchain).
- **New `utils.withCargo`** — emits a shell snippet that runs its body with a `_v_flakes_cargo` shell function bound to a working cargo. Tries nix cargo on PATH first (probed with `cargo --version`, not just `command -v`, so a present-but-broken rustup shim doesn't count); falls back **loudly** to `rustup run nightly cargo` with a warning naming the caller and suggesting `rs` be added to `utils.combine`; hard-errors if neither is reachable. Used by:
  - `py.pyprojectHook` — `cargo -Zscript pyproject_merge.rs` now goes through `withCargo`, so a `py`-only combine no longer silently dispatches through whatever cargo PATH happens to surface.
  - `github.cargoNightly` (consumed by `git_ops` and `code_duplication`) — the previous silent rustup fallback was replaced with the same loud-warn / hard-error shape and gained the working-cargo probe.

## v1.6.0

- `github`: **Breaking** — the `excalidraw` param and bundled `ex` / `ex-to-md` / `md-to-ex` tools are removed. The standalone `ex` script now lives in the user's personal scripts (`~/nix/home/scripts/excalidraw.rs`); the markdown/mermaid integration is gone entirely. Drop any `excalidraw = { ... };` from your `github { ... }` call.
- `rs`: new `lints` param (default `true`) — manages `[lints.rust]` (or `[workspace.lints.rust]` when `[workspace]` is present) in `Cargo.toml` on shell entry. Default body: `unused_features = "allow"`. Pass `false` to disable, or an attrset to extend (per-key `.replace`/`.augment`/`.exclude` from `utils/core.nix` apply). Other lint sections (e.g. `[lints.clippy]`) are left alone.
  ```nix
  rs = v-utils.rs { inherit pkgs rust; lints = { unused_imports = "warn"; }; };
  rs = v-utils.rs { inherit pkgs rust; lints = false; };  # opt out
  ```
- `readme-fw`: **Breaking** — assets directory moved from `.readme_assets/` to `docs/.readme_assets/`. Run: `mv .readme_assets/ docs/.readme_assets/`
- `readme-fw`: `arch.mermaid` in `docs/.readme_assets/` is now embedded as a fenced mermaid block in the README
- `readme-fw`: warns at eval time if any file in `docs/.readme_assets/` is unrecognized and would be silently excluded
- `github`: new `jobs.*.hooks` param to override the `on:` triggers per workflow file:
  ```nix
  jobs.errors.hooks = { push = { branches = [ "main" ]; }; pull_request = {}; workflow_dispatch = {}; };
  ```
- `github`: new conditional release gate — release workflow only proceeds if `Cargo.toml` version changed since the previous commit

---

## v1.5.0

**Breaking: `github` now requires `enable = true`**
- `github` module has a new master switch `enable` that defaults to `false`.
  Without it, no CI workflows, pre-commit hooks, gitignore, or label sync are generated — only standalone workflows (`syncFork`, `gitlabSync`, `release`) still work.
  **All existing projects must add `enable = true`:**
  ```nix
  github = v-utils.github { inherit pkgs pname; enable = true; /* ... rest of params */ };
  ```
  A warning is printed at eval time if `enable`-gated fields are passed but `enable` is false.

**Breaking: array fields now require explicit `.augment` or `.replace`**
- Directly assigning a list to a field that already has a list now errors instead of silently augmenting:
  ```nix
  # old — used to silently append
  jobs.errors = [ "rust-miri" ];
  # new — must be explicit
  jobs.errors.augment = [ "rust-miri" ];  # append
  jobs.errors.replace = [ "rust-miri" ];  # replace entirely
  ```
  Applies across all modules (`rs`, `py`, `github`, file modules).

### v1.5.5
- `github`: Python projects now get a `pytest` GHA job when `py` module is passed

### v1.5.6
- Excalidraw: light/dark theme support

### v1.5.7
- Pre-commit: `cargo-autoinherit` added for Rust projects

### v1.5.8–18
- `rs`: new `config` param for arbitrary `.cargo/config.toml` extensions:
  ```nix
  rs = v-utils.rs { inherit pkgs rust; config = { build.jobs = 4; }; };
  ```

---

## v1.4.88–121

### v1.4.88–99
- `github`: top-level `install` param — nix packages applied to all CI job sections; per-section `install` still overrides:
  ```nix
  github = v-utils.github {
    install = { packages = [ "mold" "pkg-config" ]; };
    jobs.errors.install = { packages = [ "wayland" ]; };  # overrides for errors section only
  };
  ```

### v1.4.105
- `github`: new `gitignore.extra` param — append extra lines to the generated `.gitignore`

### v1.4.107
- `github`: new `syncFork` param — generates a daily-scheduled + manually-triggerable GHA workflow to rebase a fork over upstream:
  ```nix
  github = v-utils.github { syncFork = true; };
  # or via jobs: jobs.sync_fork = true;
  ```

### v1.4.118
- `github`: `langs` param deprecated — pass language modules directly, langs is now inferred:
  ```nix
  # old
  github = v-utils.github { inherit pkgs pname; langs = [ "rs" ]; };
  # new
  github = v-utils.github { inherit pkgs pname rs; };
  ```

### v1.4.119
- `py`: `ruff` param removed — ruff.toml is now always copied
- `py`: `pyproject.toml` tool sections (`tool.pytest`, `tool.ty`, `tool.inline-snapshot`) are now fully overwritten on each shell entry, not just appended when missing
- `py`: expanded ruff/pyproject linting defaults

---

## v1.4.0

**Breaking: `github` module**
- `jobsErrors`, `jobsWarnings`, `jobsOther` params removed. Use `jobs` instead:
  ```nix
  # old
  github = v-utils.github { jobsErrors = [ "rust-tests" ]; jobsWarnings = [ "rust-clippy" ]; };
  # new
  github = v-utils.github { jobs = { default = true; }; };
  # or granular:
  github = v-utils.github { jobs.errors.augment = [ "rust-miri" ]; jobs.warnings.exclude = [ "rust-doc" ]; };
  ```
- `jobs = { default = true; }` auto-populates jobs based on `langs` (e.g. `rs` gives rust-tests, rust-clippy, etc.)
- New params: `preCommit = { semverChecks = false; }`, `traceyCheck`, `styleCheck`

**Breaking: `rs` module**
- `build` param restructured: `log_directives`/`git_version` bools replaced by `build.workspace` map:
  ```nix
  # old
  build = { log_directives = true; git_version = true; };
  # new
  build.workspace = { "./" = [ "git_version" "log_directives" ]; };
  ```
- New params: `deny`, `tracey`, `style` (bool at v1.4.0, later becomes attrset)
- Now exposes `enabledPackages` - add to `packages` in devShell

### v1.4.1-10
- `defaults` param on `readme-fw` - when `true`, `licenses` can be omitted (defaults to Blue Oak)
- `rs.build`: `deprecate` module parses `since` markings, `force` mode added
- `rust-unused-features` added to default rs jobs

### v1.4.11-20
- `codestyle` replaces `rust_style`: `rs.style` changes from `bool` to attrset:
  ```nix
  # old
  style = true;
  # new
  style = { format = true; check = false; modules = { instrument = true; }; };
  ```
- `rust_style.rs` expanded: recognizes missing embeds for format strings
- `build.rs` modules now generate named functions; fixed extra closing brace bug
- `readme_fw`: architecture link joined into best_practices footnote
- Pre-commit: `nuke-snapshots` added for rs
- Codestyle version auto-bumping in CI

### v1.4.21-30
- Label sync now runs silently in background; on failure retries with output on next shell entry
- `binstall` integration: `releaseLatest` on `github` module for rolling releases per platform
- `default: bool` convention replaces `= {}` for defaults across modules
- Bump script fixes for personal binstalls
- `defaults` primitive added to `utils` to prevent naming mismatches (`default`/`defaults` aliases)

### v1.4.31-40
- **Breaking: `rs` now requires `rust` param** (the nix toolchain package):
  ```nix
  rs = v-utils.rs { inherit pkgs rust; };
  ```
  This prepends nix rust to PATH so it takes precedence over rustup shims.
- Release workflow fixes
- Bump script hardcodes removed

### v1.4.41-50
- GitLab mirror sync: `gitlabSync = { mirrorBaseUrl = "https://gitlab.com/user"; }` on `github`
  - Requires `GITLAB_TOKEN` secret
- `github` module accepts `rs` param to inherit style/tracey settings automatically:
  ```nix
  github = v-utils.github { inherit pkgs pname rs; };
  ```
- Binstall hook forces updates when outdated
- Gitignore matching improvements

### v1.4.51-60
- `v-utils.utils.combine` helper to merge modules:
  ```nix
  combined = v-utils.utils.combine [ rs github readme ];
  # then: packages = combined.enabledPackages; shellHook = combined.shellHook;
  ```
- `code-duplication` GHA workflow added (shared warning job)
- Lazy codestyle install (at pre-commit time, not shell entry)
- Treefmt no longer gets stuck with prompts

### v1.4.61-70
- `jobs.errors.install = { packages = [ "wayland" ]; }` - nix packages for CI jobs
- Qlty init fixes
- `enabledPackages` on `github` now includes `treefmt`

### v1.4.71-80
- LD_LIBRARY_PATH set for runtime library loading in CI
- `openssl.out` and `openssl.dev` auto-included in nix deps for jobs
- Dep updates now only run on minor+ version bumps (not patches)

### v1.4.81-87
- GitLab sync: LFS handling (skip during push, upload separately, disable LFS on mirror)
- `rs.targets` param for extra cargo target config in `.cargo/config.toml`
- Label sync state caching
- Readme-fw: logo auto-discovery from `.readme_assets/logo.(md|html)`

---

## v1.3.0

**New: `rs` module** for Rust project configuration:
```nix
rs = v-utils.rs {
  inherit pkgs;
  cranelift = true;
  build = { log_directives = true; git_version = true; };
};
# use rs.shellHook and add to devShell
```
- Copies rustfmt.toml, cargo config, generates build.rs
- `files.rust.build` added

### v1.3.1-3
- `rs.build`: doesn't assume top-level placement; uses parent dir of manifest file
- `cargo-semver-checks` added to pre-commit for rs
- Build.rs formatting fix

### v1.3.4-6
- `deprecate` module for build.rs: enforce removal of `#[deprecated]` items by version
- Lazy loading for build.rs modules
- `force` option on deprecation to rewrite all `since` attributes

### v1.3.7-10
- `cargo-deny` integration (`deny.toml` copied to project)
- `tracey` spec coverage tool integration
- `rust_style.rs` linter added
- Pre-commit: semver-checks

---

## v1.2.0

**New: `git_ops` with `sync-labels`** - automatic GitHub label synchronization:
```nix
github = v-utils.github {
  # ...existing params...
  labels = { defaults = true; extra = [{ name = "custom"; color = "ff0000"; }]; };
};
```
- `enabledPackages` now includes `git_ops` (was `git`)

### v1.2.1-4
- `build.rs` added to `files.rust`
- Optional `cranelift` backend support in cargo config
- Label duplicate color detection

---

## v1.1.0

**Breaking: `hooks` module merged into `github`**

```nix
# old (v1.0)
shellHook = ''
  ${v-utils.hooks.treefmt}
  ${v-utils.hooks.preCommit}
'';

# new (v1.1)
github = v-utils.github { inherit pkgs pname; langs = [ "rs" ]; };
# github.shellHook handles workflows + hooks + gitignore
# github.enabledPackages has required packages
```
- `v-utils.hooks` still exists as deprecated backward-compat alias
- `treefmt.nix` moved from `hooks/` to `files/`
- New: `v-utils.utils` module with `setDefaultEnv` and `requireEnv` helpers

---

## v1.0.0

Initial release. Modules:
- `files`: licenses (plain paths), rustfmt, deny, toolchain, config, clippy, python/ruff, golang/gofumpt, gitignore, gitattributes
- `hooks`: treefmt, pre-commit, append_custom
- `readme-fw`: README generation from `.readme_assets/`
- `workflows`/`ci`: GHA workflow generation

---

## Migration cheat-sheet

**v1.2 projects -> latest** (ask_llm, nautilus, polymarket_mm, prettify_log, shorts_basket, site, snapshot_fonts):
1. Change ref to `v1.4`
0. Add `enable = true` to your `github` call — **without this, nothing is generated**
2. `files.licenses.blue_oak` is now `{ name = "..."; path = ...; }`, not a plain path.
   If using `readme-fw` with `defaults = true`, you can drop explicit license params entirely.
3. `readme-fw` licenses changed from `[{ name = "Blue Oak 1.0.0"; outPath = "LICENSE"; }]` to `[{ license = v-utils.files.licenses.blue_oak; }]`
4. `github` params: replace `jobsErrors`/`jobsWarnings`/`jobsOther` with `jobs = { default = true; }`
5. Add `rs = v-utils.rs { inherit pkgs rust; };` if using Rust
6. Pass `rs` to `github`: `github = v-utils.github { inherit pkgs pname rs; };`
7. Consider using `v-utils.utils.combine [ rs github readme ]` instead of manually joining shellHooks

**v1.3 projects -> latest** (tg_admin):
1. Change ref to `v1.4`
0. Add `enable = true` to your `github` call — **without this, nothing is generated**
2. Steps 3-7 above
3. `rs` module: `build` param changed from `{ log_directives; git_version; }` to `{ workspace = { "./" = [...]; }; }`
4. `rs` now requires `rust` param: `v-utils.rs { inherit pkgs rust; }`
5. `style` changed from bool to attrset: `style = { format = true; check = false; }`
