Collection of reusable Nix components for project configuration.

# Modules

## rs
Rust project configuration combining rustfmt, cargo config, and build.rs generation.
- Cranelift backend support
- cargo-deny integration
- [tracey](https://github.com/bearcove/tracey) spec coverage
- [codestyle](https://crates.io/crates/codestyle) linting

## github
GitHub integration: workflows, git hooks, gitignore, and label sync.
- `v_flakes org sync <ORG>` (`nix profile install github:EV-Main/v_flakes#v_flakes`): converges org custom property definitions to `cli/org_properties.json`
- Pre-commit hooks with treefmt
- CI workflow generation (errors, warnings, other)
- Automatic gitignore based on project languages
- `.envrc` (`envrc.impure` for an `--impure` nix wrapper, `envrc.extra` for repo lines)

## files
File templates: rustfmt.toml, cargo config, deny.toml, treefmt, gitignore, envrc.

## readme-fw
README generation framework from `docs/.readme_assets/` directory.
- Supports `.md` and `.typ` sources
- Badge generation (msrv, crates.io, docs.rs, loc, ci, build_time, test_time, size)
- License file management
