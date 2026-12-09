# v_flakes
<br>
[![errors](https://img.shields.io/endpoint?url=https://gist.githubusercontent.com/valeratrades/b48e6f02c61942200e7d1e3eeabf9bcb/raw/v_flakes-errors.json)](https://github.com/EV-Main/v_flakes/actions/workflows/errors.yml?query=branch%3Amain)
[![warnings](https://img.shields.io/endpoint?url=https://gist.githubusercontent.com/valeratrades/b48e6f02c61942200e7d1e3eeabf9bcb/raw/v_flakes-warnings.json)](https://github.com/EV-Main/v_flakes/actions/workflows/warnings.yml?query=branch%3Amain)

Collection of reusable Nix components for project configuration.

## Modules

### rs
Rust project configuration combining rustfmt, cargo config, and build.rs generation.
- Cranelift backend support
- cargo-deny integration
- [tracey](https://github.com/bearcove/tracey) spec coverage
- [codestyle](https://crates.io/crates/codestyle) linting

### github
GitHub integration: workflows, git hooks, gitignore, and label sync.
- `v_flakes org sync <ORG>` (`nix profile install github:EV-Main/v_flakes#v_flakes`): converges org custom property definitions to `cli/org_properties.json`
- Pre-commit hooks with treefmt
- CI workflow generation (errors, warnings, other)
- Automatic gitignore based on project languages
- `.envrc` (`envrc.impure` for an `--impure` nix wrapper, `envrc.extra` for repo lines)

### files
File templates: rustfmt.toml, cargo config, deny.toml, treefmt, gitignore, envrc.

### readme-fw
README generation framework from `docs/.readme_assets/` directory.
- Supports `.md` and `.typ` sources
- Badge generation (msrv, crates.io, docs.rs, loc, ci, build_time, test_time, size)
- License file management
<!-- markdownlint-disable -->
<details>
<summary>
<h2>Installation</h2>
</summary>

TODO


</details>
<!-- markdownlint-restore -->

## Usage
```nix
{
  inputs.v-utils.url = "github:valeratrades/.github";

  outputs = { self, nixpkgs, v-utils, ... }:
    let
      pkgs = import nixpkgs { system = "x86_64-linux"; };
      pname = "my-project";

      rs = v-utils.rs {
        inherit pkgs;
        tracey = true;
        style.format = true;
        style.modules = {
          prefer_ahash = true; # enforce ahash over std HashMap (default: false)
        };
      };

      github = v-utils.github {
        inherit pkgs pname rs;
        langs = [ "rs" ];
        jobs.default = true;
      };

      readme = v-utils.readme-fw {
        inherit pkgs pname;
        rootDir = ./docs/.readme_assets/.;
        oldestSupportedVersion = "nightly-2026-06-29";
        defaults = true;
        badges = [ "msrv" "crates_io" "docs_rs" "loc" "ci" ];
      };

      # Combine all modules - automatically collects enabledPackages and shellHook
      combined = v-utils.utils.combineModules [ rs github readme ];
    in
    {
      devShells.default = pkgs.mkShell {
        inherit (combined) shellHook;
        packages = combined.enabledPackages;
      };
    };
}
```

## Architecture

<img src="./docs/.readme_assets/arch.png" alt="Architecture" width="60%">
## Bundled Tools

The `rs` module bundles these tools from crates.io:
- **tracey** - spec coverage measurement
- **codestyle** - code style linting and auto-formatting

Version checks run on shell entry in this repo to detect when updates are needed.


<br>

#### Dev links
- <sup><a href="./docs/ARCHITECTURE.md">architecture</a></sup>
- <sup><a href="https://github.com/EV-Main/.github/blob/main/code/STYLE.md">style</a></sup>
- <sup><a href="https://github.com/EV-Main/.github/tree/main/code/conventions">conventions</a></sup>
- <sup><a href="https://github.com/EV-Main/.github/blob/main/code/conventions/git">contributing</a></sup>

#### License

<sup>
	Licensed under <a href="LICENSE">Blue Oak 1.0.0</a>
</sup>

<br>

<sub>
	Unless you explicitly state otherwise, any contribution intentionally submitted
for inclusion in this crate by you, as defined in the Apache-2.0 license, shall
be licensed as above, without any additional terms or conditions.
</sub>

