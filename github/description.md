GitHub integration module combining workflows, git hooks, and related tooling.

Usage:
```nix
github = v-utils.github {
  enable = true;  # Enable CI workflows, pre-commit hooks, gitignore, label sync
  inherit pkgs pname rs;  # Pass language modules — langs is inferred automatically
  # inherit py tex;       # Pass any combination; langs = ["rs" "py" "tex"] inferred
  # required of a rust repo: the oldest toolchain the code builds on (a nightly date or a version). CI job "Rust <it>" on release tags; define once, pass to readme-fw too
  oldestSupportedVersion = "nightly-2026-06-29";
  # newestSupportedNightly = "nightly-2026-09-01";  # optional: the newest nightly it is known to build on; its own CI job
  gitignore.extra = "_scripts/node_modules";  # Appended to generated .gitignore
  lfs = false;  # null (default): don't touch .gitattributes; false: explicitly opt out of LFS for known binary patterns; true: track them via LFS

  # Top-level install applies to all sections (errors, warnings, other, release)
  # Per-section install overrides this.
  install = { packages = [ "mold" "pkg-config" ]; };

  # Checks ("particles", github/particles): listed in `jobs.errors` or `jobs.warnings`, that list their
  # severity. `nix run .#test` runs them all (v_flakes' flake-utils / flake-parts add `apps.test`);
  # errors.yml / warnings.yml run that section's, and write its README badge (readme_fw `ci`).
  jobs = {
    default = true;  # the languages' default particles in every section (rs, py, js modules passed above)

    errors = {
      default = true;
      augment = [
        "rust-miri"                                       # one v_flakes ships (github/particles/catalog.nix)
        { name = "rust-tests"; args.skipPatterns = [ "slow" ]; }
        { name = "e2e"; program = e2eApp; }               # the repo's own: an executable derivation
        { name = "checks"; builds = checks; }             # building derivations is the work
        (js.playwright { name = "e2e"; package = "frontend"; config = "tests/e2e"; })
      ];
      exclude = [ "rust-doc" ];   # a default's name; one that names no default throws
      install = { packages = [ "wayland" "libxkbcommon" ]; };  # nixpkgs attrs: CI jobs' nix-shell, v_flakes' particles' PATH
      # hooks: override the `on` triggers for this workflow (default: push)
      # workflow_dispatch is always appended automatically unless you set it explicitly.
      hooks = { push = { branches = [ "main" ]; }; pull_request = { }; };
    };
    warnings = {
      exclude = [ "code-duplication" ];  # the default, replaced by the one below
      augment = [
        { name = "rust-doc"; args.package = "my_crate"; }
        { name = "code-duplication"; args.excludePatterns = [ "src/i18n/*.ts" ]; }  # qlty globs, alike by nature
      ];
    };
    other.augment = [ "loc-badge" ];  # not checks: loc-badge, asset-gate
  };

  # A particle: { name; program | builds; prepare ? null; ci ? null; ciCache ? null; }
  #   program  runs at the repo root, bringing its own runtimeInputs (no `nix develop`)
  #   prepare  setup left out of `seconds`, timed and reported on its own as `prepare_seconds` (the js module's
  #            `npm ci` where node_modules is absent; rust-tests' warm `cargo nextest run --no-run`)
  #   ci       { job; work; post ? [ ]; timedIf ? null; }: its own CI job, for what CI needs that the local run doesn't (miri's toolchain)
  #   ciCache  { paths; hashFiles; stamp ? _; sweep ? _; restored ? _; }, or a list of them (`rs.ciCache`: cargo's target and registry,
  #            swept to the units the run read; `restored` runs after any restore), the particle's job keeps between runs

  labels = {
    enable = true;    # Auto-sync labels on every commit, from the pre-commit hook (default: true)
    defaults = true;  # Include default labels (default: true)
    extra = [         # Additional labels
      { name = "priority:high"; color = "ff0000"; description = "High priority"; }
    ];
  };
  preCommit = {
    semverChecks = false;  # Run cargo-semver-checks (default: false, can be very slow)
  };
  # Copy convention files (e.g. GIT_CONVENTION.md) from github.com/<owner>/<owner>
  # or github.com/<owner>/.github on shell entry. Cached per v_flakes version, so
  # subsequent rebuilds are no-ops until v_flakes itself is bumped. Default: false.
  conventions = true;
  # Style settings are inherited from rs module automatically.
  # Rust particles and rust pre-commit steps run in `rs.cargoRoot`.
  # Override with style = { ... } or traceyCheck = ... if needed.

  # Binary releases — one workflow per target (release-{shortName}.yml)
  # Enabled by presence, disabled with `enable = false`
  release = { };  # Defaults: push to v* tags + workflow_dispatch, standard targets
  # OR customize:
  release = {
    targets = [ "x86_64-unknown-linux-gnu" "x86_64-apple-darwin" "aarch64-apple-darwin" ];
    aptDeps = [ "libssl-dev" ];  # Optional apt deps for linux builds
    # hooks: override `on` triggers (default: push.tags = ["v[0-9]+.*"]; workflow_dispatch always appended)
    hooks = { push.tags = [ "v[0-9]+.*" ]; push.branches = [ "release" ]; };
    # gate: shell condition, run at the repo root — release only runs if true. Default: no gate (always run).
    gate = "\"$(git show HEAD~1:Cargo.toml | grep '^version' | head -1)\" != \"$(grep '^version' Cargo.toml | head -1)\"";
    # cargoTomlPath: path to the binary crate's Cargo.toml (relative to repo root).
    # Required in workspaces where the root has no [package] section. Default: "<rs.cargoRoot>/Cargo.toml".
    cargoTomlPath = "./social_networks/Cargo.toml";
  };

  # Sync fork over upstream via rebase (daily schedule + manual trigger)
  # Can also be set via jobs.sync_fork = true;
  syncFork = true;

  # GitLab mirror sync (triggers on any push)
  gitlabSync = { mirrorBaseUrl = "https://gitlab.com/user"; };
  # Repo name appended from GitHub context. Requires GITLAB_TOKEN secret

  # skills.yml for a repo shipping agent skills (https://github.com/EV-Main/skills): `skargo check`
  # on PRs, `skargo publish` on main. skargo defaults to the EV-Main/skills rev in pins/skargo.nix.
  skills = { };
  skills = { skargo = "."; };  # the skills repo itself checks with its own skargo

  # visual-baselines.yml: on PRs touching `paths` (every PR when null), render the baselines under `dir`
  # on ubuntu-latest, upload them as the `visual-snapshots` artifact, and fail when they're stale.
  visualBaselines = {
    dir = "frontend/tests/__screenshots__";
    render = "accept-test";  # flake app: writes the current render of every baseline into `dir`
    gate = "test";           # optional flake app: exits non-zero when the render differs from the committed baselines, by the repo's comparator.
                             #   null (default): byte-exact, the job fails when `render` changed anything under `dir`
    paths = [ "frontend/**" "flake.nix" "flake.lock" ];  # optional
    rustCache = "uikit";     # optional rust-cache shared-key
  };

  # `nix run .#figma -- --folder <folder> --name <repo>` (shared/figma-render.nix, the same text either way): the file
  # named after the repo in that Figma folder is created or overwritten. `folder` defaults to the FIGMA_FOLDER variable
  # (set it org-wide). on = "gha": figma.yml, on a `v*` tag, a `[figma]` comment (by an owner, member or collaborator;
  # a PR's renders its head) or a dispatch. on = "publish": github's `publish` app runs it after pushing the tag, on
  # this machine (`apps.publish = github.publish;`); for a render that needs what only a developer's machine has.
  figma = { on = "gha"; };
  figma = { on = "publish"; folder = "https://www.figma.com/files/team/<team>/folder/<id>"; };

  # release-typst.yml: on a `v*` tag, `nix build .#<typRelease.package>` (default "default"; must hold `typ.document`'s
  # files); each `output.*` goes on the Release as `<repo>.*`. With the typ module's `html`, the site goes to GitHub Pages:
  # output.html as index.html, or with the typ module's `lang` each language's `output.<code>.html` as `<code>/index.html`
  # and a root redirecting to `lang`'s. sync-github switches Pages to the Actions source once (the site is public even for
  # a private repo).
  inherit typ;
  # packages too slow to build in CI: `publish` (`apps.publish = github.publish;`) builds them here and pushes them to
  # valeratrades.cachix before tagging; the release substitutes them, never builds them, and merges each into the site root.
  typRelease = { package = "document"; prebuilt = [ "blueprint" ]; };

  # Publish packages.default to a cachix cache on every push to main, so downstream
  # flakes substitute instead of rebuilding. Requires CACHIX_AUTH_TOKEN; public repos only.
  publishCachix = "valeratrades";
};
```

Then use in devShell:
```nix
devShells.default = pkgs.mkShell {
  shellHook = github.shellHook;
  packages = [ ... ] ++ github.enabledPackages;
};
```

The shellHook will:
- Copy workflow files to .github/workflows/
- Write `.github/actions/nix-env/action.yml`: the generated workflows' Nix install and `cache`, for hand-written workflows to take in one step
- Set up git hooks (pre-commit with treefmt integration)
- Copy gitignore based on specified langs
- Copy gitattributes when `lfs` is set (true to track via LFS, false to explicitly opt out)

Label sync also runs todo-sync: every `<comment-leader>TODO<bangs>:` comment in the repo (e.g. `//TODO:`, `#TODO!!:`; no space after the leader, so `// TODO:` and `OWNER_TODO:` are ignored) becomes a
`ext:from_todo` issue, and closing that issue deletes the comment from the file.

- Keep the whole comment on one line. It is read from `TODO` to end of line, so a wrapped
  continuation never reaches the issue and survives the deletion as orphaned prose.
- Fixture paths are skipped, so test data containing that literal is left alone — see
  `FIXTURE_PATHSPECS` in `github/git-ops.rs` for the exact list.

enabledPackages includes:
- `git_ops` - GitHub operations (sync-github, etc.)
- `code_duplication` - Run the same duplication detection used in CI locally (requires qlty)

## Hand-written workflows

```yaml
steps:
  - uses: actions/checkout@v5
  - uses: ./.github/actions/nix-env
    with:
      rust-cache: uikit  # optional: Swatinem/rust-cache under this shared-key, keyed on the dev shell's rustc, with RUSTC_WRAPPER unset
      cachix-auth-token: ${{ secrets.CACHIX_AUTH_TOKEN }}  # optional, `cache.cachix` only: push what the job builds. Without it, pull only and keep builds in the lean cache
  - run: nix develop --command cargo test
```

## visualBaselines

`render` and `gate` run in the dev shell (`nix develop --command nix run .#<app>`), so they can use its toolchain and env without listing them in `runtimeInputs`.
Refresh the committed baselines from a run's render:

```sh
rm -f <dir>/**/*.png
gh run download <run-id> -n visual-snapshots -D <dir>
```

## figma

`apps.figma` is `@evinvest/figma-render`'s bin over the repo's suite (sites_tools' `mkLanding` has one) and passes its
arguments on. It runs as plain `nix run`, outside the dev shell, so the render is of the committed tree. Secrets:
`FIGMA_OAUTH`, the bin's `oauth.json` from a machine logged in to the account that owns the folder; `FIGMA_TOKEN`, a
personal access token of that account with `folders:read` (90 days at most, rotate it). Under `on = "publish"` the
machine has both in the bin's state dir (`$XDG_STATE_HOME/evinvest-figma-render/`: `oauth.json` from its login,
`token`), and `gh` reads FIGMA_FOLDER unless `folder` is set.
