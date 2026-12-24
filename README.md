# noctalia-bitbucket

A [Noctalia](https://docs.noctalia.dev) shell plugin that shows Bitbucket Cloud pull requests waiting on your review, for one or more accounts. The plugin itself lives in [`bitbucket/`](bitbucket/README.md), shaped like a [community-plugins](https://github.com/noctalia-dev/community-plugins) entry.

![Bitbucket panel and bar widget](bitbucket/thumbnail.webp)

Design: [docs/spec.md](docs/spec.md). API research with sources: [docs/research.md](docs/research.md).

## Install without Nix

Copy or link `bitbucket/` to `~/.local/share/noctalia/plugins/bitbucket`, then:

```sh
noctalia msg plugins enable diegobarrosa/bitbucket
```

Set the token in Settings, Plugins, Bitbucket (the gear). See the [plugin README](bitbucket/README.md) for token sources and several accounts.

## Install with Nix (home-manager)

The flake exports `packages.<system>.default` (a Noctalia path source) and `homeManagerModules.default`. The module works with any home-manager setup, on NixOS or not, together with the Noctalia home-manager module.

```nix
{
  inputs.noctalia-bitbucket.url = "github:diegobarrosaraya/noctalia-bitbucket";

  # in your home-manager configuration
  imports = [ inputs.noctalia-bitbucket.homeManagerModules.default ];

  programs.noctalia-bitbucket = {
    enable = true;
    accounts.work = {
      email = "you@example.com";
      tokenFile = "/run/secrets/bitbucket-token-work";
      workspaces = [ "example-team" ];
    };
    accounts.personal.tokenCommand = [ "secret-tool" "lookup" "service" "bitbucket" ];
  };
}
```

Each account sets exactly one of `tokenFile`, `tokenCommand` or `tokenEnv`. The module has no option for the token itself, so it never lands in the Nix store. It writes the accounts (names, emails, paths, commands) to a JSON file in the store and points the plugin at it.

### The token with sops-nix

On NixOS, decrypt the token to `/run/secrets` and give it to your user:

```nix
sops.secrets."bitbucket-token-work" = {
  owner = "you";
  mode = "0400";
};
```

Then set `tokenFile = "/run/secrets/bitbucket-token-work";`.

With sops-nix's home-manager module instead:

```nix
sops.secrets."bitbucket-token-work" = { };
programs.noctalia-bitbucket.accounts.work.tokenFile = config.sops.secrets."bitbucket-token-work".path;
```

agenix works the same way: pass `config.age.secrets.<name>.path`.

## Development

```sh
nix develop -c luau tests/run.luau   # unit tests
noctalia plugins lint bitbucket      # manifest and settings check
nix flake check                      # tests and a home-manager module check
```

Link `bitbucket/` into `~/.local/share/noctalia/plugins/` while working on it. Script edits reload by themselves.

## License

MIT
