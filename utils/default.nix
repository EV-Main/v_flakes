let
  core = import ./core.nix;

  # Every shell entry (each direnv load) re-runs the hook, so its steady state execs nothing:
  # outputs are compared with bash builtins, and work is redone only when its inputs changed.
  # Stamps hold full input contents rather than mtimes, so a stale one only costs a rerun.
  shellPrelude = ''
    _vf_stamps="''${XDG_CACHE_HOME:-$HOME/.cache}/v_flakes/stamps/''${PWD//\//%}"
    _vf_gitconfig=.git/config
    if [ -f .git ]; then # worktree: `.git` names its gitdir, whose `commondir` holds the shared config
      read -r _vf_gd < .git
      _vf_gd=''${_vf_gd#gitdir: }
      if [ -f "$_vf_gd/commondir" ]; then
        read -r _vf_cd < "$_vf_gd/commondir"
        [[ $_vf_cd == /* ]] && _vf_gd=$_vf_cd || _vf_gd=$_vf_gd/$_vf_cd
      fi
      _vf_gitconfig=$_vf_gd/config
      unset _vf_gd _vf_cd
    fi
    _vf_hooks=''${_vf_gitconfig%/config}/hooks # shared by every worktree
    _vf_same() {
      [ -f "$1" ] && [ -f "$2" ] || return 1
      local a b
      IFS= read -rd "" a < "$1"
      IFS= read -rd "" b < "$2"
      [[ $a == "$b" ]]
    }
    _vf_cp() { _vf_same "$1" "$2" || cp -f "$1" "$2"; }
    _vf_any() { [ -e "$1" ]; } # pass it a glob
    _vf_inputs() {
      local f c
      _vf_in=$1
      shift
      for f; do
        if [ -f "$f" ]; then IFS= read -rd "" c < "$f"; _vf_in+=$'\x1f+'"$c"; else _vf_in+=$'\x1f-'; fi
      done
    }
    # <name> <key> <file>...: true while the files hold what they held at `_vf_stamp <name>` under the same key
    _vf_fresh() {
      local s=
      _vf_inputs "''${@:2}"
      [ -f "$_vf_stamps/$1" ] && IFS= read -rd "" s < "$_vf_stamps/$1"
      [[ $s == "$_vf_in" ]] && return
      [ -d "$_vf_stamps" ] || mkdir -p "$_vf_stamps"
      return 1
    }
    _vf_stamp() { _vf_inputs "''${@:2}"; printf '%s' "$_vf_in" > "$_vf_stamps/$1"; }
    _vf_replay() {
      local w
      [ -s "$_vf_stamps/$1.warn" ] || return 0
      IFS= read -rd "" w < "$_vf_stamps/$1.warn"
      printf '%s' "$w" >&2
    }
  '';

  # Wrap a raw shellHook string into the opaque form expected by `combine`.
  # All v_flakes producer modules expose `shellHook` via this helper rather
  # than as a plain string. That way `pkgs.mkShell { shellHook = mod.shellHook; }`
  # fails with a Nix "cannot coerce attrset to string" error, forcing the
  # consumer to route through `combine` (which installs the repo-root guard).
  mkShellHook = raw:
    if !(builtins.isString raw)
    then throw "v_flakes.utils.mkShellHook: expected a string, got ${builtins.typeOf raw}"
    else { __vFlakesHook = raw; };

  # Throws if the value was not produced via `mkShellHook` — that catches consumers
  # passing plain strings into `combine` (which would silently bypass the guard).
  rawShellHook = h:
    if builtins.isAttrs h && h ? __vFlakesHook then h.__vFlakesHook
    else
      throw ''
        v_flakes: shellHook must be constructed via utils.mkShellHook.
        Got: ${if builtins.isString h
               then "a plain string (use `utils.mkShellHook \"...\"` to wrap it)"
               else builtins.typeOf h}
      '';

  # For splicing one module's hook outside `combine`: module hooks call the `_vf_*` helpers.
  unwrapShellHook = h: shellPrelude + rawShellHook h;

  # Helper to allow both `default` and `defaults` as aliases for the same attribute.
  # When one is provided, both are set to the same value. When neither is provided, neither is set
  # (allowing downstream `or` fallbacks to work correctly).
  # Usage: let cfg = optionalDefaults args; in cfg.default or someDefault
  optionalDefaults = args:
    let
      hasDefault = args ? default;
      hasDefaults = args ? defaults;
      # Only add default/defaults if at least one was explicitly provided
      value = if hasDefault then args.default else args.defaults;
    in
    if hasDefault || hasDefaults
    then args // { default = value; defaults = value; }
    else args;

  maskSecret = s: isSecret:
    if !isSecret then s else
    let len = builtins.stringLength s;
    in if len < 8 then "[REDACTED]"
    else (builtins.substring 0 2 s) + "..." + (builtins.substring (len - 2) 2 s);

  maskSh = ''
    _mask() {
      val="$1"; secret="$2"
      if [ "$secret" = "true" ]; then
        if [ ''\${#val} -lt 8 ]; then
          printf "[REDACTED]"
        else
          printf "%s..%s" "''\${val:0:2}" "''\${val: -2}"
        fi
      else
        printf "%s" "$val"
      fi
    }
  '';

  # Emit a shell snippet that runs `body` with a `_v_flakes_cargo` shell function
  # bound to whichever cargo we can find — preferring a working `cargo` on PATH
  # (i.e. the nix-provided toolchain when `rs` is included in combine), and
  # only falling back to a *global rustup* invocation if there is no working
  # cargo on PATH. The fallback is loud (prints a warning naming `caller` and
  # nudging the user to add `rs` to utils.combine). If neither is available,
  # we hard-error rather than silently skip the hook.
  #
  # The `cargo --version` (and `rustup run nightly cargo --version`) probe is
  # there to catch the case where a rustup shim exists on PATH but dispatches
  # to a broken toolchain (e.g. its patchelf'd ELF interpreter is a nix-store
  # glibc that got GC'd) — `command -v` succeeds for that shim but the shim
  # itself fails. We want that to be treated as "no working cargo".
  #
  # Usage:
  #   ${withCargo { caller = "py"; body = ''
  #     _v_flakes_cargo -Zscript -q ${./pyproject-merge.rs} ./pyproject.toml ${a} ${b}
  #   ''; }}
  withCargo = { caller, body }: ''
    if command -v cargo >/dev/null 2>&1 && cargo --version >/dev/null 2>&1; then
      _v_flakes_cargo() { command cargo "$@"; }
    elif command -v rustup >/dev/null 2>&1 && rustup run nightly cargo --version >/dev/null 2>&1; then
      echo "warning: v_flakes ${caller}: no working nix cargo on PATH — falling back to 'rustup run nightly cargo'. Add 'rs' to utils.combine to silence." >&2
      _v_flakes_cargo() { rustup run nightly cargo "$@"; }
    else
      echo "error: v_flakes ${caller}: needs cargo on PATH (add 'rs' to utils.combine, or install rustup with the nightly toolchain)." >&2
      exit 1
    fi
    ${body}
    unset -f _v_flakes_cargo
  '';

  # crates.io answers 403 to requests without a User-Agent naming a contact:
  # https://crates.io/data-access. `curl -sf` reports that as an empty body, which
  # every caller below reads as "no newer version" — silent, and wrong.
  cratesIoAgent = "v_flakes (https://github.com/EV-Main/v_flakes)";

  # Generate shell command to check if a crate is outdated and auto-bump
  # Uses crates.io API to get latest version, with proper semver comparison
  # If outdated and bumpScript is provided, runs the script to update
  #
  # Parameters:
  #   name: crate name on crates.io
  #   currentVersion: current version string (X.Y.Z)
  #   bumpScript: path to bump-crate.rs script (optional)
  #   mode: "binstall" or "source" (default: "binstall")
  #   versionVarPostfix: postfix for version variable name (default: "Version")
  checkCrateVersion = { name, currentVersion, bumpScript ? null, mode ? "binstall", versionVarPostfix ? "Version" }: ''
    _check_crate_${builtins.replaceStrings ["-"] ["_"] name}() {
      local latest
      latest=$(curl -sf -A "${cratesIoAgent}" "https://crates.io/api/v1/crates/${name}" 2>/dev/null | \
        grep -o '"newest_version":"[^"]*"' | head -1 | cut -d'"' -f4)
      if [ -n "$latest" ]; then
        # Parse semver components (handles X.Y.Z, ignores pre-release suffixes)
        IFS='.-' read -r cur_major cur_minor cur_patch _ <<< "${currentVersion}"
        IFS='.-' read -r lat_major lat_minor lat_patch _ <<< "$latest"
        # Compare: latest > current means outdated
        if [ "$lat_major" -gt "$cur_major" ] 2>/dev/null || \
           ([ "$lat_major" -eq "$cur_major" ] && [ "$lat_minor" -gt "$cur_minor" ]) 2>/dev/null || \
           ([ "$lat_major" -eq "$cur_major" ] && [ "$lat_minor" -eq "$cur_minor" ] && [ "$lat_patch" -gt "$cur_patch" ]) 2>/dev/null; then
          echo "⚠️  ${name} ${currentVersion} is outdated (latest: $latest), bumping..."
          ${if bumpScript != null then ''
          if yes | ${bumpScript} --crate "${name}:${mode}" --version-var-postfix "${versionVarPostfix}"; then
            echo "✅ ${name} bumped to $latest. Please restart shell and commit changes."
          else
            echo "❌ Failed to bump ${name}"
          fi
          '' else ''
          echo "   No bump script configured"
          ''}
        fi
      fi
    }
    _check_crate_${builtins.replaceStrings ["-"] ["_"] name}
  '';

  # Install/upgrade a crates.io binary into ~/.cargo/bin, prebuilt when the crate
  # publishes binstall tarballs and from source when it does not. Queries crates.io
  # for the newest version and skips the work when that is already what is installed.
  #
  # NB: $HOME/.cargo/bin is *appended*, not prepended, on purpose. Prepending would
  # put the rustup shim ahead of the nix-provided cargo, and rustup would then
  # dispatch every `cargo` call to a rustup toolchain — which can be broken (e.g.
  # its ELF interpreter is a nix-store glibc that got GC'd), surfacing as
  # `error: command failed: 'cargo' / No such file or directory` right here.
  binstallCrate = { name }:
    let var = builtins.replaceStrings [ "-" ] [ "_" ] name; in ''
      case ":$PATH:" in *":$HOME/.cargo/bin:"*) ;; *) export PATH="$PATH:$HOME/.cargo/bin" ;; esac
      _${var}_installed=$(cargo install --list 2>/dev/null | grep "^${name} v" | grep -oP '\d+\.\d+\.\d+' || echo "")
      _${var}_latest=$(curl -sf -A "${cratesIoAgent}" "https://crates.io/api/v1/crates/${name}" 2>/dev/null | grep -o '"newest_version":"[^"]*"' | head -1 | cut -d'"' -f4)
      if [ -n "$_${var}_latest" ] && [ "$_${var}_installed" != "$_${var}_latest" ]; then
        echo "Installing ${name}@$_${var}_latest..."
        cargo binstall "${name}@$_${var}_latest" --no-confirm -q 2>/dev/null || cargo install "${name}@$_${var}_latest" -q
      fi
      unset _${var}_installed _${var}_latest
    '';

  # `binstallCrate` for a shell hook: only a missing binary installs in the foreground. An
  # installed one has its crates.io lookup detached, at most daily, its output shown on the next entry.
  binstallOnEntry = { name }:
    let log = "\"$_vf_stamps/${name}.update\""; in ''
      case ":$PATH:" in *":$HOME/.cargo/bin:"*) ;; *) export PATH="$PATH:$HOME/.cargo/bin" ;; esac
      if ! command -v ${name} >/dev/null 2>&1; then
        ${binstallCrate { inherit name; }}
      else
        [ -s ${log}.warn ] && { _vf_replay ${name}.update; : > ${log}.warn; }
        printf -v _vf_now '%(%s)T' -1
        _vf_last=0
        [ -f ${log} ] && read -r _vf_last < ${log}
        if (( _vf_now - _vf_last >= 86400 )); then
          [ -d "$_vf_stamps" ] || mkdir -p "$_vf_stamps"
          printf '%s\n' "$_vf_now" > ${log}
          ( ( { ${binstallCrate { inherit name; }} } > ${log}.log 2>&1; mv -f ${log}.log ${log}.warn ) </dev/null >/dev/null 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- & ) # direnv reads the env dump off fd 3 until every holder closes it
        fi
        unset _vf_now _vf_last
      fi
    '';
in
{
  setDefaultEnv = { name, default, is_secret ? false }:
    let
      maskedDefault = maskSecret default is_secret;
      secretFlag = if is_secret then "true" else "false";
    in
    ''
      ${maskSh}
      if [ -z "''\${${name}}" ]; then
        export ${name}="${default}"
        echo "⚠️  [WARN] Default used for ${name} = ${maskedDefault}"
      else
        __val="''\${${name}}"
        __disp="$(_mask "$__val" "${secretFlag}")"
        echo "ℹ️  [INFO] ${name} is set: ''\${__disp}"
      fi
    '';

  requireEnv = { name, is_secret ? false }:
    let
      secretFlag = if is_secret then "true" else "false";
    in
    ''
      ${maskSh}
      if [ -z "''\${${name}}" ]; then
        echo "❌ [ERROR] Required env ${name} is missing"
        exit 1
      else
        __val="''\${${name}}"
        __disp="$(_mask "$__val" "${secretFlag}")"
        echo "✅ [OK] Required env ${name} is present: ''\${__disp}"
      fi
    '';

  # GitHub Actions step asserting a repo/org secret is present before it gets used.
  # GitHub substitutes a missing secret with the empty string and would otherwise
  # fail deep inside whatever consumes it — this surfaces it loud and early.
  # The secret is injected as an env var (kept off the command line, masked in logs);
  # `hint` lines are appended as extra `::error::` annotations for setup guidance.
  # A private repo on a Free-plan org can't see org secrets, so an empty value there
  # most likely means "set org-wide but unreachable" rather than "never set" — the
  # message branches on github.event.repository.private to say which.
  requireSecret = { name, hint ? [ ] }: {
    name = "Ensure ${name} secret is configured";
    env = { ${name} = "\${{ secrets.${name} }}"; };
    run = builtins.concatStringsSep "\n"
      ([
        "if [ -z \"\${${name}}\" ]; then"
        "  echo \"::error::Secret '${name}' is not set (empty in this job).\""
        "  if [ \"\${{ github.event.repository.private }}\" = \"true\" ]; then"
        "    echo \"::error::This repo is PRIVATE. On GitHub Free-plan orgs, organization secrets are NOT exposed to private repos — if '${name}' is set org-wide it still won't reach here. Fix: set it repo-level (gh secret set ${name} -R \${{ github.repository }}), or upgrade the org to Team/Enterprise.\""
        "  else"
        "    echo \"::error::Add it under Settings → Secrets and variables → Actions (repo-level, or org-level with 'All repositories' visibility — org secrets reach public repos on any plan).\""
        "  fi"
      ] ++ (map (l: "  echo \"::error::${l}\"") hint) ++ [
        "  exit 1"
        "fi"
      ]) + "\n";
  };

  # Default GitHub Actions `on` triggers for standard CI workflows.
  # Fires on every push, every PR, and allows manual dispatch.
  # Override per-section via jobs.errors.hooks = { ... } in github/default.nix.
  # Every pushed commit, exactly once: a PR's commits already ran on their branch push.
  defaultHooks = {
    push = { };
  };

  # `v_flakes.flake-utils` / `v_flakes.flake-parts` already give every flake an `apps.help`; this is for adding `about`:
  #   apps.help = v_flakes.utils.help { inherit pkgs self system; about = "what isn't a flake output"; };
  help = { pkgs, self, system, about ? "" }: import ./help.nix {
    inherit pkgs about;
    apps = self.apps.${system} or { };
    packages = self.packages.${system} or { };
    devShells = self.devShells.${system} or { };
  };

  inherit binstallCrate binstallOnEntry checkCrateVersion optionalDefaults mkShellHook unwrapShellHook withCargo;
  publish = pkgs: import ./publish.nix { inherit pkgs; };
  inherit (core) mergeConfig;

  # Combine multiple v-utils modules into a single shell configuration
  # Extracts enabledPackages and shellHook from each module and combines them
  #
  # Usage:
  #   combined = v-utils.utils.combine { inherit rust; modules = [ rs github readme ]; };
  #   devShells.default = pkgs.mkShell {
  #     packages = combined.enabledPackages;
  #     shellHook = combined.shellHook;
  #   };
  #
  # `rust` is the nix rust toolchain package (e.g. `rs.rust`) and is REQUIRED:
  # combine prepends `${rust}/bin` to PATH before any module hook runs, so every
  # module is guaranteed a working cargo for the custom rust scripts its hook
  # invokes (append-custom.rs, pyproject-merge.rs, code-duplication, …). No
  # rustup fallback, no `rust != null` gates downstream — provision it or fail.
  #
  # Each module should have optional `enabledPackages` (list) and `shellHook` (string) attributes.
  # Missing attributes are treated as empty.
  #
  # The combined shellHook is wrapped in a guard that aborts (exit 1) whenever
  # the shell is not anchored at the git repo root:
  #   - no git repository — module hooks write files via relative paths, so a
  #     missing repo means we have no anchor and risk dumping files in arbitrary
  #     locations.
  #   - CWD is not the git repo root (e.g. `nix develop ..` from inside a
  #     subdirectory) — otherwise generated `.github/`, `.gitignore`,
  #     `.gitattributes`, etc. would pollute that subdirectory.
  #
  # The abort is `exit 1`, not a mere skip of our own hooks. A `nix develop`
  # shellHook is *sourced* into the bash that drives the dev shell (this is why
  # the no-git `exit 1` already tears the whole thing down), so exiting here
  # hijacks and aborts the ENTIRE enclosing flake.nix shellHook — including
  # whatever the consumer concatenated around `${combined.shellHook}`. That is
  # the intended blast radius: if we cannot trust the anchor, nothing should
  # run, not just the parts we own. We still print a warning explaining why.
  # determinate_nix (default true): abort the dev shell unless the evaluating nix
  # has lazy-trees on (i.e. Determinate Nix). Stock nix produces flake.lock NAR
  # hashes that diverge from CI, so private git inputs fail to verify. There is no
  # eval-time way to detect Determinate (nixVersion is identical, settings aren't
  # readable from eval), so the check lives here in the sourced shellHook.
  #
  # `generator` is this v_flakes' own `{ stamp = self.lastModified; rev; }`, filled in by
  # v_flakes' flake outputs; consumers never pass it. `null` for v_flakes' own repo. See
  # `generationGuard`.
  combine = { rust, modules, generator, determinate_nix ? true }:
    assert (rust != null) || throw "v_flakes.utils.combine: `rust` is required — pass the nix rust toolchain (e.g. `rs.rust`) so module hooks have a guaranteed cargo on PATH.";
    let
      # Generated files are written on every shell entry, so a shell built on an older
      # v_flakes (a stale direnv env, an old worktree's lock) silently rewrites them with its
      # older output. `.v_flakes.lock` records the generator that last wrote the repo; an older
      # one refuses to run at all. Its other lines are repo state (`git_ops sync-github`), kept as-is.
      generationGuard = if generator == null then "" else ''
        _vf_gen=${toString generator.stamp}
        _vf_locked= _vf_locked_rev= _vf_lock_rest=
        if [ -f .v_flakes.lock ]; then
          while IFS= read -r _vf_l || [ -n "$_vf_l" ]; do
            if [[ $_vf_l =~ ^([0-9]+)\ (.*)$ ]]; then _vf_locked=''${BASH_REMATCH[1]} _vf_locked_rev=''${BASH_REMATCH[2]}; else _vf_lock_rest+=$_vf_l$'\n'; fi
          done < .v_flakes.lock
        fi
        if [ -n "$_vf_locked" ] && (( _vf_locked > _vf_gen )) && [ "''${V_FLAKES_FORCE:-}" != 1 ]; then
          printf '%s\n' \
            "✘ v_flakes: this repo's generated files come from a newer v_flakes ($_vf_locked_rev) than this shell's (${generator.rev})." \
            "  The shell would overwrite them with older output. Reload it (\`nix-direnv-reload\`), or update the input (\`nix flake update v_flakes\`)." \
            "  To overwrite anyway: V_FLAKES_FORCE=1 nix develop" >&2
          exit 1
        fi
      '';
      generationStamp = if generator == null then "" else ''
        _vf_lock="$_vf_gen ${generator.rev}"
        [ "$_vf_locked $_vf_locked_rev" = "$_vf_lock" ] || printf '%s\n%s' "$_vf_lock" "$_vf_lock_rest" > .v_flakes.lock
        unset _vf_gen _vf_locked _vf_locked_rev _vf_lock _vf_lock_rest _vf_l
      '';
      # `nix` is usually NOT on the devShell's own PATH — mkShell does not inherit the
      # user profile. On NixOS it leaks in via /run/current-system/sw/bin, which is the
      # only reason this ever passed; against a profile-based install the probe found
      # nothing, that read as "lazy-trees != true", and every shell hard-failed on a
      # machine which was in fact running Determinate. So locate nix before judging, and
      # when it genuinely cannot be found, warn rather than fail — unverifiable is not
      # the same as violated, and we necessarily got here via a working nix anyway.
      determinateGuard = if !determinate_nix then "" else ''
        _vf_nix=
        for _vf_cand in nix "$HOME/.nix-profile/bin/nix" /nix/var/nix/profiles/default/bin/nix /run/current-system/sw/bin/nix; do
          if command -v "$_vf_cand" >/dev/null 2>&1; then _vf_nix="$_vf_cand"; break; fi
        done
        if [ -z "$_vf_nix" ]; then
          echo "warning: v_flakes: found no 'nix' to verify lazy-trees with — skipping the Determinate Nix check." >&2
        else
          _vf_nixconf=("$_vf_nix|$NIX_CONFIG|$NIX_CONF_DIR|$NIX_USER_CONF_FILES" "''${NIX_CONF_DIR:-/etc/nix}/nix.conf" "''${NIX_CONF_DIR:-/etc/nix}/nix.custom.conf" "''${XDG_CONFIG_HOME:-$HOME/.config}/nix/nix.conf")
          if ! _vf_fresh lazy-trees "''${_vf_nixconf[@]}"; then # only a pass is stamped; a nix swapped under unchanged config files goes unnoticed
            if [ "$("$_vf_nix" config show lazy-trees 2>/dev/null)" != true ]; then
              printf '%s\n' \
                "✘ This repo requires Determinate Nix (lazy-trees=true)." \
                "  Stock nix produces flake.lock NAR hashes that diverge from CI — private inputs fail to verify." \
                "  Install: https://determinate.systems/nix   NixOS: nix.settings.lazy-trees = true" >&2
              exit 1
            fi
            _vf_stamp lazy-trees "''${_vf_nixconf[@]}"
          fi
        fi
        unset _vf_nix _vf_cand _vf_nixconf
      '';
      getPackages = m: m.enabledPackages or [ ];
      # Each module's shellHook is opaque (built via mkShellHook). unwrap throws
      # if a plain string slipped in — that's a programmer error we want loud.
      getHook = m: if m ? shellHook then rawShellHook m.shellHook else "";
      combinedHooks = builtins.concatStringsSep "\n" (builtins.filter (h: h != "") (map getHook modules));

      # Advisory: flag heavyweight duplicated flake inputs (e.g. several nixpkgs revs pulled in because sub-inputs don't `follows` the root nixpkgs). Each
      # redundant copy is eval-only, so GC reaps it and the next full eval
      # re-fetches hundreds of MB. `--offline` guarantees the check itself never fetches
      max_duplication_mb = 20;
      dedupeCheck = ''
        if command -v jq >/dev/null 2>&1 && ! _vf_fresh dedupe "" flake.lock; then
          { _vf_dups="$(nix flake archive --json --offline 2>/dev/null | jq -r '
            def walk: .inputs // {} | to_entries[] | [.key, (.value.path // null)], (.value | walk);
            [walk] | map(select(.[1] != null)) | group_by(.[0])
            | map(select((map(.[1]) | unique | length) > 1))
            | .[] | .[0][0] as $n | (map(.[1]) | unique)[] | "\($n)\t\(.)"' 2>/dev/null)"
          if [ -n "$_vf_dups" ]; then
            _vf_over="$(printf '%s\n' "$_vf_dups" | while IFS=$'\t' read -r _n _p; do
              printf '%s\t%s\n' "$_n" "$(du -sm "$_p" 2>/dev/null | cut -f1)"
            done | awk -F'\t' '
              { tot[$1] += $2; if ($2+0 > max[$1]) max[$1] = $2; cnt[$1]++ }
              END { for (n in tot) { w = tot[n] - max[n]; if (w > ${toString max_duplication_mb}) printf "%s\t%d\t%d\n", n, w, cnt[n] } }')"
            if [ -n "$_vf_over" ]; then
              echo "" >&2
              echo "⚠️  v_flakes: duplicate flake inputs — redundant copies re-fetched after every GC:" >&2
              printf '%s\n' "$_vf_over" | while IFS=$'\t' read -r _n _w _c; do
                echo "      • $_n — $_c copies, ~''${_w}MB wasted" >&2
              done
              echo "    Cause: sub-inputs pin their own nixpkgs instead of following the root." >&2
              echo "    Fix in flake.nix inputs, then run \`nix flake lock\`:" >&2
              echo "      <input>.inputs.nixpkgs.follows = \"nixpkgs\";" >&2
              echo "" >&2
            fi
          fi; } 2> "$_vf_stamps/dedupe.warn"
          _vf_stamp dedupe "" flake.lock
        fi
        _vf_replay dedupe
      '';

      # `nix run .#help` is the one entrypoint a stranger (or an agent) can find
      # without reading flake.nix, so every repo owes one. Both spellings `nix run`
      # accepts are probed — `apps.<sys>.help` (bare `.#help` does not fall back to
      # it) and `packages.<sys>.help`, which `.#help` does resolve.
      helpCheck = ''
        if command -v nix >/dev/null 2>&1 && ! _vf_fresh help "" flake.nix flake.lock; then # an apps.help defined outside flake.nix is only seen once flake.nix or flake.lock changes
          if ! nix eval --quiet ".#apps.${rust.system}.help.type" >/dev/null 2>&1 && ! nix eval --quiet .#help.type >/dev/null 2>&1; then # `.type`: forcing the whole app would fail on any undescribed app
            echo "" >&2
            echo "⚠️  v_flakes: this repo defines no \`nix run .#help\`." >&2
            echo "    Every v_flakes consumer owes one — the entrypoint listing what the repo can do." >&2
            echo "    Build outputs through v_flakes' flake-utils / flake-parts re-export (it injects one), or add to the per-system outputs of flake.nix:" >&2
            echo "      apps.help = v_flakes.utils.help { inherit pkgs self system; };" >&2
            echo "" >&2
          fi 2> "$_vf_stamps/help.warn"
          _vf_stamp help "" flake.nix flake.lock
        fi
        _vf_replay help
      '';
    in
    {
      enabledPackages = builtins.concatLists (map getPackages modules);
      shellHook = ''
        if [ ! -e .git ]; then
          _v_flakes_repo_root="$(git rev-parse --show-toplevel 2>/dev/null)" || {
            echo "error: v_flakes shellHook requires a git repository" >&2
            exit 1
          }
          echo "warning: v_flakes shellHook aborting entire flake.nix hook — CWD is not repo root ($PWD != $_v_flakes_repo_root)" >&2
          exit 1
        fi
        ${shellPrelude}
        ${determinateGuard}
        ${generationGuard}
        # Guarantee cargo for the rust scripts module hooks invoke.
        export PATH="${rust}/bin:$PATH"
        ${combinedHooks}
        ${generationStamp}
        ${dedupeCheck}
        ${helpCheck}
      '';
    };
}
