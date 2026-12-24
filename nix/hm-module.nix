# Home-manager module for the plugin. Works with any home-manager setup, on
# NixOS or not, and needs no secret tool: each account points at a token file
# (sops-nix, agenix, anything) or a command. There is no option for a token
# value, so a token can never end up in the Nix store.
self:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.programs.noctalia-bitbucket;
  id = "diegobarrosa/bitbucket";

  account = types.submodule {
    options = {
      email = mkOption {
        type = types.str;
        default = "";
        description = "Atlassian account email. With it the token is sent as Basic auth, without it as Bearer.";
      };
      tokenFile = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "/run/secrets/bitbucket-token-work";
        description = "File that holds only the API token, read at runtime.";
      };
      tokenCommand = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "secret-tool" "lookup" "service" "bitbucket" ];
        description = "Program and arguments that print the API token. Runs without a shell.";
      };
      tokenEnv = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Environment variable of the Noctalia process that holds the API token.";
      };
      workspaces = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Workspace slugs to include. Empty means every workspace the token can see.";
      };
      repositories = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "workspace/repo entries to scan for review requests. Empty means the most recently updated ones.";
      };
    };
  };

  toEntry =
    name: a:
    lib.filterAttrs (_: v: v != null && v != "" && v != [ ]) {
      inherit name;
      inherit (a) email workspaces repositories;
      token_file = a.tokenFile;
      token_command = a.tokenCommand;
      token_env = a.tokenEnv;
    };

  # Names, emails, paths and commands only: never a token.
  accountsFile = pkgs.writeText "noctalia-bitbucket-accounts.json" (
    builtins.toJSON (lib.mapAttrsToList toEntry cfg.accounts)
  );

  sources = a: lib.count lib.id [ (a.tokenFile != null) (a.tokenCommand != [ ]) (a.tokenEnv != null) ];
in
{
  options.programs.noctalia-bitbucket = {
    enable = lib.mkEnableOption "the Bitbucket pull request plugin for Noctalia";
    package = mkOption {
      type = types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
      defaultText = lib.literalExpression "noctalia-bitbucket.packages.\${system}.default";
      description = "Plugin package; its output is used as a Noctalia path source.";
    };
    accounts = mkOption {
      type = types.attrsOf account;
      default = { };
      description = "Bitbucket accounts. Empty leaves setup to the Noctalia settings window.";
    };
    refreshInterval = mkOption {
      type = types.ints.between 120 3600;
      default = 300;
      description = "Seconds between refreshes.";
    };
    maxRepositories = mkOption {
      type = types.ints.between 1 100;
      default = 25;
      description = "Repositories scanned for review requests per account, when none are listed.";
    };
    showWaiting = lib.mkEnableOption "pull requests waiting on you" // { default = true; };
    showMine = lib.mkEnableOption "your own pull requests" // { default = true; };
    showReviewed = lib.mkEnableOption "pull requests you reviewed" // { default = true; };
    showBuilds = lib.mkEnableOption "build state of your pull requests" // { default = true; };
  };

  config = lib.mkIf cfg.enable {
    assertions = lib.mapAttrsToList (name: a: {
      assertion = sources a == 1;
      message = "programs.noctalia-bitbucket.accounts.${name}: set exactly one of tokenFile, tokenCommand or tokenEnv.";
    }) cfg.accounts;

    programs.noctalia.settings = {
      plugins.enabled = [ id ];
      plugins.source = [
        {
          name = "noctalia-bitbucket";
          kind = "path";
          location = "${cfg.package}";
          enabled = true;
        }
      ];
      plugin_settings.${id} = {
        refresh_interval = cfg.refreshInterval;
        max_repositories = cfg.maxRepositories;
        show_waiting = cfg.showWaiting;
        show_mine = cfg.showMine;
        show_reviewed = cfg.showReviewed;
        show_builds = cfg.showBuilds;
      }
      // lib.optionalAttrs (cfg.accounts != { }) { accounts_file = "${accountsFile}"; };
    };
  };
}
