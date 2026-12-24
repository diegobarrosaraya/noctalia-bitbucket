# Evaluates the home-manager module against stub options and checks the result.
{ pkgs, self }:
let
  inherit (pkgs) lib;
  id = "diegobarrosa/bitbucket";
  stub = {
    options.assertions = lib.mkOption {
      type = lib.types.listOf lib.types.unspecified;
      default = [ ];
    };
    # Same type as the Noctalia module's settings, so list merging is the real one.
    options.programs.noctalia.settings = lib.mkOption {
      type = (pkgs.formats.toml { }).type;
      default = { };
    };
    config._module.args.pkgs = pkgs;
  };
  eval =
    cfg:
    (lib.evalModules {
      modules = [
        self.homeManagerModules.default
        stub
        cfg
      ];
    }).config;

  good = eval {
    programs.noctalia-bitbucket = {
      enable = true;
      accounts.work = {
        email = "you@example.com";
        tokenFile = "/run/secrets/bitbucket-token-work";
        workspaces = [ "example-team" ];
      };
      accounts.personal.tokenCommand = [ "secret-tool" "lookup" "service" "bitbucket" ];
    };
    programs.noctalia.settings.plugins.enabled = [ "other/plugin" ];
  };
  s = good.programs.noctalia.settings;
  ps = s.plugin_settings.${id};
  accounts = builtins.fromJSON (builtins.readFile ps.accounts_file);
  byName = lib.listToAttrs (map (a: lib.nameValuePair a.name a) accounts);

  both = eval {
    programs.noctalia-bitbucket = {
      enable = true;
      accounts.x = {
        tokenFile = "/x";
        tokenCommand = [ "pass" ];
      };
    };
  };
  none = eval {
    programs.noctalia-bitbucket = {
      enable = true;
      accounts.x = { };
    };
  };
  bare = eval { programs.noctalia-bitbucket.enable = true; };

  checks = {
    "enabled list keeps other plugins" = lib.elem "other/plugin" s.plugins.enabled && lib.elem id s.plugins.enabled;
    "path source added" = (lib.head s.plugins.source).kind == "path";
    "two accounts in the file" = lib.length accounts == 2;
    "work account" = byName.work.token_file == "/run/secrets/bitbucket-token-work" && byName.work.email == "you@example.com";
    "empty values left out" = !(byName.personal ? email) && !(byName.personal ? token_file);
    "no token key ever" = lib.all (a: !(a ? token)) accounts;
    "defaults" = ps.refresh_interval == 300 && ps.show_builds;
    "two token sources fail" = !(lib.all (a: a.assertion) both.assertions);
    "no token source fails" = !(lib.all (a: a.assertion) none.assertions);
    "valid config passes" = lib.all (a: a.assertion) good.assertions;
    "no accounts means no file" = !(bare.programs.noctalia.settings.plugin_settings.${id} ? accounts_file);
  };
  failed = lib.attrNames (lib.filterAttrs (_: ok: !ok) checks);
in
assert lib.assertMsg (failed == [ ]) "module checks failed: ${lib.concatStringsSep ", " failed}";
pkgs.runCommand "noctalia-bitbucket-module-check" { } "touch $out"
