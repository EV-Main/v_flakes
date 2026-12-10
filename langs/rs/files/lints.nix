{ pkgs, extend ? { } }:
let
  core = import ../../../utils/core.nix;

  # `extend` applies to `rust` only.
  base = {
    "unused_features" = "allow";
    "stable_features" = "allow"; # a newer toolchain stabilizes what the pinned one still gates; code quality over feature-gate churn
  };

  # Top-level keys are tool names, placed under either [lints] or [workspace.lints].
  tools = {
    rust = core.mergeConfig base extend;
    #cargo = {
    #  "non_kebab_case_bins" = "allow";
    #};
    # opt-in clippy lints the org style wants; seeded, a key the consumer already sets wins
    clippy = {
      "integer_division" = "warn"; # show intent: `div_floor` / `div_ceil` / `checked_div`, or allow at the site
      "if_not_else" = "warn"; # state conditions positively
      "disallowed_methods" = "deny"; # clippy.nix's list
      "float_cmp" = "allow"; # is bad for `==` direct comparisons, but `<` and `>` should be allowed
      "len_zero" = "allow"; # `.empty()` is O(1) but on &str only
      "len_without_is_empty" = "allow";
      "undocumented_unsafe_blocks" = "warn";
    };
  };
in
(pkgs.formats.toml { }).generate "cargo-lints.toml" tools
