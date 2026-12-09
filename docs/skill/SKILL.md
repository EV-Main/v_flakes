---
name: v-flakes
description: "Rules for working in ~/s/ev/v_flakes (the shared Nix parts collection consumed by every other repo via `v_flakes.url = github:EV-Main/v_flakes?ref=v1.6`). Read BEFORE editing anything under ~/s/ev/v_flakes, and before changing how any repo consumes v_flakes — covers how to release, what the pin policy is, and what re-exports exist. Also read before creating or labelling a GitHub issue in any v_flakes consumer: the label set and its lint come from here. Also read before editing any Cargo.toml: how a crate depends on another repo we own (local path overrides) is set here."
metadata:
  version: "0.1.0"
---

# v_flakes

Shared Nix parts. Every consumer repo pins exactly one input:

```nix
inputs.v_flakes.url = "github:EV-Main/v_flakes?ref=v1.6";
```

and takes everything else off the re-exports — never its own `nixpkgs` / `flake-utils` / `rust-overlay` / `pre-commit-hooks` / `flake-parts` / `process-compose-flake` / `devenv` input.

```nix
outputs = { self, v_flakes }:
  let inherit (v_flakes) flake-utils pre-commit-hooks; in
  flake-utils.lib.eachDefaultSystem (system:
    let
      pkgs = import v_flakes.default_nixpkgs { inherit system; config.allowUnfree = true; };
      rust = v_flakes.rs.default_nightly system;
    in { ... });
```

`default_nixpkgs` is a bare source tree for `import`; `v_flakes.nixpkgs` is the same rev as a flake, for consumers that need `.lib` (or that pass `inputs.nixpkgs` on to a third-party flakeModule, as devenv's does).

## Releasing

```
cnix_release --ignore-cargo --patch --fast 
```

Run it from `main`, tree clean. It pushes `main`, force-updates `release` / `v1` / `v1.6`, and
tags `v1.6.N`. `__scripts/release.sh` is the slow path (runs `cargo t` + `cargo release` first) —
use it only when `cli/src/` changed.

Prefer using `patch` unless some MASSIVE breaking changes happened. In which case you consult with me, and it will be me specifically who runs the command. Because if you push a minor+ version, I'll need to manually update all consumers to it, so just don't.

and another thing, - for `patch` updates no verification whatsoever is needed, you can just push push push, - we are the only consumers mostly, so we won't break nobody who doesn't opt into getting broken. Don't even ask me, just push the release and don't think about it.

## Pin policy

`default_nixpkgs.nix` and `rs/default_nightly.nix` fork the toolchain derivation for the whole fleet. Moving either requires at least a MINOR bump (a new `vX.Y` branch), never a patch.

## Adding an input

Anything added here lands in every consumer's lock. Follow the nested `nixpkgs` of whatever you add (`<input>.inputs.<sub>.inputs.nixpkgs.follows = "nixpkgs"`) — the devShell prints a duplicate-input warning with the wasted size if you miss one. Verify with:

```
nix flake metadata --json | jq '[.locks.nodes|to_entries[]|select(.value.locked.repo=="nixpkgs")]|length'
```

It must be 1.

## Generated files

`.cargo/config.toml`, `.github/workflows/*`, `README.md`, `.gitignore`, `.treefmt.toml` are
written by v_flakes' own shellHook. They drift dirty on shell entry; that is normal, and the
release commits them.
Don't modify them by hand; ignore their appearence in diffs.

`.v_flakes.lock` names the v_flakes that last wrote them, and is committed with them. A shell
on an older v_flakes refuses to start (a stale direnv env would otherwise roll the files back);
`nix-direnv-reload` or `nix flake update v_flakes` fixes it, `V_FLAKES_FORCE=1 nix develop` overrides.

## Developing against another repo we own

For local dev against the sibling checkout, add path ref overrides to the untracked `[patch.crates-io]` in `.cargo/config.toml`.
Manifest names it by version always.
Cargo merges config tables up the tree, so main's `[patch]` also applies in worktrees nested under `.claude/worktrees/`.
The lock cargo writes under the override names those crates by path, which a Nix build cannot vendor: on a commit staging `Cargo.lock`, the pre-commit hook gives them crates.io's source and checksum, and stops the commit when crates.io has no such version. Publish the dependency before committing a manifest that asks for its new version.

JS: the package's directory goes in the gitignored `_.js-local.json` beside `package.json` (`{"@evinvest/uikit": "/home/v/s/ev/web_std/ts/uikit"}`); `js-local` (in the `js` module's shell) copies its `package.json` and built `files` over the installed copy, or into `node_modules` when nothing installed it (not published yet, or reached only through another of our packages, as `@evinvest/keymap` through uikit). Copied, not linked: a link resolves `react` from the checkout, a second React.
`package.json` runs it after every install: `"postinstall": "[ -z \"$IN_NIX_SHELL\" ] || js-local"` (a Nix build has neither the map nor the command). After rebuilding the dep, run `js-local` again. A worktree needs its own copy of the map.

## Build cache (kache)

The rs module's shell writes kache as `rustc-wrapper` into the git-excluded `.cargo/local.toml` and puts its `cargo` shim on PATH, so a new worktree reuses main's compiled deps. Design: `docs/ARCHITECTURE.md`, "Compile reuse across checkouts".

- `rs { kache = false; }` builds with no wrapper at all.
- Generated rustflags are strings under `target.'cfg(..)'` keys. No cargo config above a repo, `~/.cargo/config.toml` included, may set those keys or `build.rustflags` as an array: cargo errors when a key is a string in one file and an array in another.

## Issues

Labels are `github/labels.nix`, synced to every consumer; `github/git-ops.rs` lints open issues on commit.

- Exactly one `i:*` per issue is required; one `t:*` and one `h:*` are strongly suggested.
- `t:architectural` is for issues where behavior stays the same and the code's shape is the deliverable; don't tag them `t:chore`/`t:feature`.
- `i:0`–`i:9` is importance, running up: `i:9` is critical, `i:3` is the default.
- When assigning `i:*` yourself, always keep on the safe side. `i:5` is already a very big issue (`i:6` is the default production bug, for comparison). `i:5`+ is reserved for implementations that drive business forward.
- `h:N` is the estimate: 68% sure it's done within N hours. Fibonacci, `h:1`–`h:233`. Round up to the next step. `t:question` gets none. With a good grasp of the scope, you can set it yourself.
- To hand an issue to Claude (CI implements it), label it `ext:claude`.
  > Agents never add `ext:claude` themselves: it starts a browser Claude session implementing the issue, (which does worse than an agent spawned properly with proper instructions).
