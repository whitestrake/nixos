{inputs, ...}: {
  flake-file.inputs.treefmt-nix = {
    url = "github:numtide/treefmt-nix";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  imports = [inputs.treefmt-nix.flakeModule];

  perSystem = {
    lib,
    pkgs,
    ...
  }: {
    treefmt = {
      programs = {
        alejandra.enable = true;
        actionlint.enable = true;
        ruff-check.enable = true;
        ruff-format.enable = true;
        shellcheck.enable = true;
        yamlfmt = {
          enable = true;
          settings.formatter = {
            type = "basic";
            retain_line_breaks = true;
            scan_folded_as_literal = true;
            eof_newline = true;
          };
        };
        mdformat = {
          enable = true;
          settings.wrap = "keep";
        };
      };

      settings = {
        formatter.nil = {
          command = lib.getExe pkgs.nil;
          options = ["diagnostics" "--deny-warnings"];
          includes = ["*.nix"];
          type = "check";
        };

        # Ruff 0.17 widened its default rule set. Keep the rules the CI
        # scripts were written against.
        formatter.ruff-check.options = ["--select" "E4,E7,E9,F"];
        formatter.actionlint.options = ["-config-file" ".github/actionlint.yaml"];
        formatter.shellcheck.options = ["-x"];

        excludes = [
          "flake.nix"
          # sops rewrites these files in its own layout on every edit.
          "modules/secrets/*.yaml"
        ];
      };
    };
  };
}
