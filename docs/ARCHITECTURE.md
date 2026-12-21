# Architecture

v-utils is a Nix flake providing reusable components for project configuration. Each module is independent and composable.

## Module Dependencies

```
flake.nix (entry point)
    │
    ├── files/         (lang-agnostic templates: gitignore, envrc, treefmt, licenses; re-exports langs/*/files)
    │
    ├── git/           (pre-commit: hooks.nix for git-hooks.nix, pre_commit.nix + pre-commit.rs for .git/hooks/custom.sh, hook-tree.sh running both over the index)
    │
    ├── github/        (depends on: files/, git/)
    │
    ├── pins/          (standalone - nixpkgs / rust-overlay revs, asserted equal to flake inputs; the skargo rev skills.yml runs; `Cargo.toml`, the crate requirements of `rs { pinDeps }`)
    │
    ├── tools/         (self-pinned binaries: qlty, cargo-machete, cargo-diet, cargo-sort-derives, kache; depend on pins/)
    │
    ├── langs/         (per-language modules: rs py js tex typ lean go)
    │   └── <lang>/files/  (that language's config templates)
    │
    ├── readme_fw/     (standalone)
    │
    ├── cli/           (the v_flakes crate: helpers the nix scripts depend on, `v_flakes` binary)
    │
    └── utils/         (standalone - helper functions)
```

## Key Entry Points

- `flake.nix` - Main flake definition, exports all modules
- `*/default.nix`, `langs/*/default.nix` - Each module's entry point

## Data Flow

1. Consumer flake imports `v-utils`
2. Consumer calls module functions with config (e.g., `v-utils.rs { pkgs; tracey = true; }`)
3. Module returns:
   - `shellHook` - Commands to run on `nix develop`
   - `enabledPackages` - Packages to include in dev shell
   - Generated files/configs

## files/

Templates for project files. Each submodule generates a derivation containing the file.

- `gitignore/` - Language-specific gitignore rules
- `envrc/` - `.envrc`, the `--impure` nix wrapper behind `impure`
- `treefmt.nix` - treefmt configuration
- `licenses/` - License file templates

## git/

The commit hooks check what is staged and nothing else; it never removes or overwrites an unstaged edit, which in a shared checkout is another agent's work.

```
 checkout (index + others' unstaged edits)        <git dir>/v_flakes-hook-tree (detached worktree, kept)
 ├ write-tree ───────── staged ──────────────────► read-tree --reset -u, clean; node_modules/, ignored `_.*` files, ignored path deps linked
 │                                                  custom.sh, then pre-commit's hooks, fix in place
 ├ index    ◄── staged→fixed diff (on success) ──── fixed  = its index
 └ worktree ◄── staged→worked diff, per file ────── worked = its index + every working change
               applied only where it applies cleanly; a staged file it can't reach fails the commit
```

- `hook-tree.sh` is put in front of pre-commit's hooks (those it stashes for) by the re-exported `pre-commit-hooks.lib.<system>.run`'s shellHook, on every shell entry, as git-hooks.nix rewrites the hook only when its config changes
- The tree sits under the git dir: nested in the main checkout, cargo reads its `.cargo/config.toml` local `[patch]`, which the clean filter keeps out of the index. Its `target/` persists between commits
- pre-commit.rs runs in the tree; what belongs to the checkout (the detached `git_ops sync-github`, the leftover `commit` file) is reached through `V_FLAKES_HOOK_ORIGIN`

## github/

GitHub-specific configuration:

- `particles/` - a repo's checks, one registry: `jobs.errors` / `jobs.warnings` list them, the list their severity. Each one is in all three of
  - `nix run .#test` (`runner.sh`; `apps.test` added by v_flakes' flake-utils / flake-parts, which find the runner in the devShell): parallel locally, per-particle status, prepare seconds and run seconds; non-zero iff an error particle fails, or with `--severity`, any it ran
  - its section's workflow: a particle with a `ci` body is a job of its own, the rest a job each running `nix run .#test -- --severity <s> <name>` over its own lean nix cache
  - its section's README badge, written by the workflow's `report` job on the default branch: passed/total and the sum of the particles' own seconds (no install or cache restore, so it compares with a serial local run)
  - `prepare` is timed apart from `program`: `<name>_prepare_seconds` beside `<name>_seconds` (the program alone), shared prepares reporting once per dependent. A particle's `badges` name job outputs the `report` job writes as gist badges, only for a succeeded job: `rust-tests`' `build` / `test`, from its warm build (`cargo nextest run --no-run`) and its run (nextest, then the doctests). Nothing else writes those keys
  - CI runs a particle in the shell's own compiler and `.cargo/config.toml`, as `nix run .#test` does locally (the canonical nightly as `langs/rs/check_nightly.nix`, without the dev extras: cargo's fingerprints are the compiler version's, so either reuses the other's builds); a `ci` body (miri's toolchain) or a `release` one (`rust-tests` on `oldestSupportedVersion`, and on `newestSupportedNightly` when set: one job each, release tags only, outside the badge; the same two feed readme-fw's `msrv` / `newest_nightly` badges) is for what that can't cover. A `ciCache` save rolls the restored entry forward, so `rs.ciCache` sweeps the cargo units this run didn't read first
  - Programs and prepares are carried as `.drv` paths, built when selected: the CI job of one section never builds another's closure
- `workflows/` - CI workflow generation (errors.yml and warnings.yml from particles; other.yml; the standalone ones)
- `cache.nix` - the only Nix install + binary-cache definition. Generated jobs inline it; hand-written workflows reach it through the generated `.github/actions/nix-env` composite action
- `labels.nix` - GitHub label synchronization
- `git-ops.rs` - Rust script for git operations; `sync-github` (detached on pre-commit) converges the GitHub repo's state, and records one-time setups (Discussions) in `.v_flakes.lock` next to the generator line

## cli/

- `org_properties.json` - org custom property definitions; `v_flakes org sync` (cli/src/main.rs) writes them, generated workflows read them (`pr_auto_review` gates claude-code-review.yml)
- `src/clean_up_gitlfs.rs` - `v_flakes clean-up-gitlfs-dangerous`: GitHub bills LFS objects until the repo is deleted, and refuses pushes whose history points at objects it lacks (GH008). So: rewrite history without the pointers no branch tip uses, push it to a new repo, transfer issues at their own numbers, swap names, archive the old one as `.bak`. Needs gh, git-lfs, git-filter-repo on PATH

## langs/rs/

Rust toolchain configuration (config templates in `files/`):

- Generates `build.rs` (git hash, log directives)
- Integrates cargo-deny for dependency auditing
- Configures tracey for spec coverage
- Sets up codestyle linting
- `pinDeps`: `cargo-pins.rs` sets the requirement of every registry dep that `pins/Cargo.toml` names, in the root and each member manifest. Versions only: features, and deps inherited or from path/git, stay with the consumer. Our own crates aren't pinned, as they release faster than v_flakes. `pinDeps = { exclude = [ … ]; }` leaves the named crates to the repo; naming one `pins/Cargo.toml` doesn't pin fails the shell
- `.cargo/config.toml` is merged: `cargo-config-merge.rs` owns only the keys v_flakes generates, the rest of the file is kept; `cargo-patch.awk`, as a git clean filter registered in `info/attributes`, keeps local `[patch.*]` out of the index

### Compile reuse across checkouts

Agents build in `.claude/worktrees/<name>/`. Each one would otherwise compile the whole dependency graph from scratch.

```
 main/                                 main/.claude/worktrees/x/
 ├ .cargo/config.toml  ◄── cargo reads both ──┤ .cargo/config.toml
 ├ target/  (own)                             ├ target/  (own)
 └───────────────┬────────────────────────────┴───────┘
                 ▼
   kache: content-addressed store + daemon, ~/.cache/kache
```

- One `target/` per checkout, plus kache. The devshell exports it as `RUSTC_WRAPPER`; one already set (CI's empty one) stays. `.cargo/local.toml` (git-excluded, included optionally by the committed `config.toml`) names a wrapper that refuses to run: cargo outside the shell has another rustc, flags and env, so its units match nothing in kache or `target/`. A clone without the shell, or a nix sandbox build, has no `local.toml` and builds on a machine without kache. rust-analyzer gets `RUSTC_WRAPPER` and `RUSTC_WORKSPACE_WRAPPER` from the shell's env (lspmux's `pass_environment` in ~/nix), so its kache keys match the shell's, and builds in its own `cargo.targetDir`, so its checks don't hold the lock the shell's builds wait on; ~/nix's `cargo -Zscript` scripts run with `RUSTC_WRAPPER` empty. The devshell uses the machine's kache, whose daemon every client talks to, so a kache bump can't leave repos with older locks on another version; `tools/kache.nix` (self-pinned, what ~/nix installs) is used only where none is installed. Where neither exists (no upstream release for the platform, as FreeBSD), the wrapper is `sccache` if on PATH, else none; v_flakes doesn't bring sccache. Its `cargo` shim goes on PATH in front of the toolchain: the shim seeds a new `target/` from the store and leases it against cleanup. kache's `cc`/`gcc` shims stay off PATH, since they would sit in front of nix's cc-wrapper; build-script runs, where `cc` work happens, are cached anyway. Workspace crates are left incremental (`KACHE_PRESERVE_INCREMENTAL`) and out of the store: kache strips `-C incremental` from what it stores, and its adaptive lane rarely caught an edit loop, so each edit compiled a crate whole (sa_server: 22s → 5s)
- Rejected, all tested:
  - A shared `target`/`build-dir`. Cargo keys workspace crates by path relative to the workspace root, so `main/lib` and `wt/lib` share a slot, and freshness is mtime: main ran the worktree's code. `-Zchecksum-freshness` fixes `.rs` sources but not build-script output, so binaries embedded the other checkout's git hash (every generated `build.rs` reads git state). `-Zfine-grain-locking` deadlocks here (cargo#17508)
  - sccache: it doesn't cache proc-macros, build-script runs or incremental crates, and it keys on absolute paths. That gave about 5% hits
- Generated `rustflags` are one space-joined string, never an array. A nested worktree's cargo loads main's `config.toml` too, and arrays concatenate across files: every flag twice, worktree units hashed apart from main's, 0 hits. A string comes from the closest file only. The generator asserts that no flag contains whitespace, because cargo splits the string on it
  - Cargo errors on every invocation when a key is a string in one config file and an array in another. nixpkgs' rustPlatform writes `target.<host triple>.rustflags` as an array into the sandbox's `/build/.cargo/config.toml`, above the source. So generated rustflags sit under `target.'cfg(..)'` keys (`tripleCfg` maps each triple), whose flags cargo joins with every matching triple key. No config up the tree, `~/.cargo/config.toml` included, may set those cfg keys or `build.rustflags` as an array
  - Tables still merge, so main's local `[patch.*]` applies in its nested worktrees
- Workspace members compile with cranelift (`cranelift-wrapper.sh` as `RUSTC_WORKSPACE_WRAPPER`, exported by the shell rather than written to config, which a nix sandbox build would read). Cargo has no per-target profile and cranelift has no wasm32, so the wrapper picks it per invocation: host target and opt-level 0 only. Deps stay on LLVM; kache caches them once anyway
- `kache = false` exports `RUSTC_WRAPPER` empty, which turns off a global wrapper too
- Misses: `kache stats --last-build`; `kache config set cache.explain_miss true` then `kache explain <crate>`; or diff the `KACHE_LOG=trace` `[key:<crate>]` lines of two checkouts

## langs/typ/

- Given `src`, the module reads every `@preview/<name>:<version>` import in it from the source text and bundles those packages from nixpkgs' `typstPackages` (or `extraPackages`, sources with a typst.toml) into the shipped `typst`. `@local` imports must come from `extraPackages`; they're linked in as-is and their own imports are bundled too. All this lets documents build in the network-less sandbox. The devShell and tinymist get the same package path. They still fall back to downloading, so adding a new import doesn't require reloading the shell
- `typst` always has the `html` feature enabled; `document` compiles `main` to PDF (plus HTML with `html = true`)

## readme_fw/

README generation from `docs/.readme_assets/`:

- Reads `description.md`, `usage.md`, etc.
- Generates badges (msrv, newest_nightly, crates.io, docs.rs, loc, ci, build_time, test_time, size). The gist-backed ones (loc, ci, build_time, test_time, size) are shields.io endpoint files that CI jobs already running write as a by-product (`github/workflows/nix-parts/shared/gist-badges.nix`); none runs work of its own. `build_time`/`test_time` are added to every repo with a root `Cargo.toml`; the `report` job writes them (prepare and run seconds of `rust-tests`)
- Compiles typst (`.typ`) to markdown if present
- Manages license file copying
