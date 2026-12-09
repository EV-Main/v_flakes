{ pkgs, extend ? { } }:
let
  core = import ../../../utils/core.nix;

  # Config keys only: a lint's level goes in the manifest's `[lints.clippy]` (lints.nix), and clippy refuses a file holding one.
  base = {
    "allow-print-in-tests" = true;
    "allow-expect-in-tests" = true;
    "allow-unwrap-in-tests" = true;
    "allow-dbg-in-tests" = true;
    disallowed-methods = map (path: { inherit path; reason = "a key is what the layout sends: bind it into ev_lib::keymap, or read KeyInput::normalized"; allow-invalid = true; }) [
      "web_sys::KeyboardEvent::code"
      "dioxus_html::events::KeyboardData::code"
    ];

    # disallowed-methods = [
    #     { path = "std::option::Option::map_or", reason = "prefer `map(..).unwrap_or(..)` for legibility" },
    #     { path = "std::option::Option::map_or_else", reason = "prefer `map(..).unwrap_or_else(..)` for legibility" },
    #     { path = "std::result::Result::map_or", reason = "prefer `map(..).unwrap_or(..)` for legibility" },
    #     { path = "std::result::Result::map_or_else", reason = "prefer `map(..).unwrap_or_else(..)` for legibility" },
    #     { path = "std::iter::Iterator::for_each", reason = "prefer `for` for side-effects" },
    #     { path = "std::iter::Iterator::try_for_each", reason = "prefer `for` for side-effects" },
    # ]
  };

  merged = core.mergeConfig base extend;
in
(pkgs.formats.toml { }).generate "clippy.toml" merged
