{ pkgs
, lib ? pkgs.lib
, # Drop the `Co-Authored-By: Claude` / `Generated with Claude Code` trailer from
  # every commit message. Off by default — opt in per repo.
  stripClaudeSignature ? false
, # `{ allow ? [ ]; }`: committed raster images must be webp (svg passes too). `allow`
  # holds repo-relative paths whose consumers need another format (a `/`-suffixed entry
  # covers a directory). Off when null.
  webAssets ? null
,
}:
let
  preCommit = if pkgs.stdenv.hostPlatform.isFreeBSD then pkgs.pre-commit.overridePythonAttrs { doCheck = false; } else pkgs.pre-commit; # its tests pull GHC, which nixpkgs can't bootstrap on FreeBSD
in
assert webAssets == null || lib.subtractLists [ "allow" ] (builtins.attrNames webAssets) == [ ]
  || throw "v_flakes files.preCommit: webAssets is { allow ? [ ]; }, got ${builtins.toJSON webAssets}";
{
  src = ./.;
  # pre-commit's install truncates the hook before writing it; a second shell reinstalling at the
  # same time reads it empty, takes it for a foreign hook and moves it to `.legacy` (migration mode).
  package = pkgs.writeShellApplication
    {
      name = "pre-commit";
      runtimeInputs = [ pkgs.flock pkgs.git ];
      text = ''
        case "''${1-}" in
          install | uninstall) exec flock "$(git rev-parse --path-format=absolute --git-common-dir)/v_flakes-hooks.lock" ${lib.getExe preCommit} "$@" ;;
          *) exec ${lib.getExe preCommit} "$@" ;;
        esac
      '';
    } // { pname = "pre-commit"; }; # git-hooks.nix branches on `package.pname` (prek vs pre-commit)
  hooks = {
    strip-claude-signature = {
      enable = stripClaudeSignature;
      name = "strip Claude Code signature";
      entry = lib.getExe (import ./strip_claude_signature.nix { inherit pkgs; });
      stages = [ "commit-msg" ];
    };
    # A package built on default_nightly makes every builder (CI, the hosts, image builds)
    # fetch the devShell's docs and rust-analyzer.
    rust-build-toolchain = {
      enable = true;
      name = "packages build on rs.build_nightly";
      files = "^flake\\.nix$";
      pass_filenames = false;
      entry = lib.getExe (pkgs.writeShellApplication {
        name = "rust-build-toolchain";
        text = ''
          if grep -q makeRustPlatform flake.nix && ! grep -q build_nightly flake.nix; then
            echo "flake.nix builds with makeRustPlatform on the dev toolchain. Give it the build one:" >&2
            echo "  build_rust = v_flakes.rs.build_nightly system;" >&2
            echo "  rustPlatform = pkgs.makeRustPlatform { rustc = build_rust; cargo = build_rust; ... };" >&2
            echo "(keep v_flakes.rs.default_nightly for the devShell)" >&2
            exit 1
          fi
        '';
      });
    };
    # Agent instructions live in CLAUDE.md; .gitignore lists AGENTS.md, which stops nothing once committed.
    no-agents-md = {
      enable = true;
      name = "no AGENTS.md";
      files = "(^|/)AGENTS\\.md$";
      entry = lib.getExe (pkgs.writeShellApplication {
        name = "no-agents-md";
        text = ''
          printf 'committed: %s\n' "$@" >&2
          echo "AGENTS.md is not kept in our repos: instructions go in CLAUDE.md, architecture in docs/ARCHITECTURE.md, invariants in docs/spec/" >&2
          exit 1
        '';
      });
    };
    # next/image and friends decode the source on every cache miss, so a 2MB png costs on each one.
    web-assets-webp = {
      enable = webAssets != null;
      name = "raster images are webp";
      files = "(?i)\\.(png|jpe?g|gif|bmp|tiff?|avif|ico|heic)$";
      excludes = map (p: "^${lib.escapeRegex p}${lib.optionalString (!lib.hasSuffix "/" p) "$"}") (webAssets.allow or [ ]);
      entry = lib.getExe (pkgs.writeShellApplication {
        name = "web-assets-webp";
        text = ''
          printf 'not webp: %s\n' "$@" >&2
          echo "convert (cwebp -q 90 photo, cwebp -lossless screenshot), or list it in webAssets.allow" >&2
          exit 1
        '';
      });
    };
    # Markdown has no include; an `<!-- embed path -->` line becomes a quoted copy of that md, refreshed on every md commit.
    md-embed = {
      enable = true;
      name = "md embeds";
      files = "\\.md$";
      pass_filenames = false; # an embedded md changing alone must refresh the mds embedding it
      require_serial = true; # `git add` takes the index lock
      entry = lib.getExe (pkgs.writeShellApplication {
        name = "md-embed";
        runtimeInputs = [ pkgs.gawk pkgs.git ];
        text = ''
          { git grep -l '^<!-- embed ' -- '*.md' || [ $? = 1 ]; } | while read -r md; do # 1 is "no match"
            gawk -v dir="$(dirname "$md")" -f ${./md_embed.awk} "$md" > "$md.embedded" || { rm "$md.embedded"; exit 1; }
            mv "$md.embedded" "$md"
            git add "$md"
          done
        '';
      });
    };
    treefmt = {
      enable = true;
      # Override entry to re-stage files after formatting.
      # This prevents pre-commit from detecting file changes and re-running hooks.
      entry = lib.mkForce "bash -c 'treefmt --no-cache \"$@\" && git add -u' --";
      # Must be serial since `git add -u` needs exclusive access to the index lock
      require_serial = true;
      settings = {
        fail-on-change = false; # GHA's job, pre-commit hooks strictly *do*
        formatters = with pkgs; [
          nixpkgs-fmt
        ];
      };
    };
  };
}
