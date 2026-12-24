# Spec: Bitbucket pull requests for Noctalia

Status: draft, waiting for approval (2026-12-24). The facts behind each choice, with sources, are in [research.md](research.md).

## Goal

A Noctalia plugin for any Bitbucket Cloud user. It shows in the bar how many open pull requests wait on your review, and it lists your open pull requests in a panel. The code, defaults, docs and fixtures name no company, workspace, repository or person.

Out of scope for version 1:

- Bitbucket Data Center (see [Later](#later)).
- Any write action: approve, merge or comment.
- Notifications.
- Persisting data across restarts.

## Plugin shape

Id `diegobarrosa/bitbucket`, folder `bitbucket/`, laid out like a community-plugins entry. `plugin_api = 48` (secret settings 47, suspend and resume callbacks 48).

| Entry | Kind | Job |
|---|---|---|
| `service` | `[[service]]` | Gets the token, does all HTTP, publishes a snapshot to `noctalia.state`. The only entry that touches the network or the token. |
| `bar` | `[[widget]]` | Draws the count from the snapshot. A click toggles the panel. |
| `panel` | `[[panel]]` | Lists the PRs from the snapshot. A click opens a PR. It asks the service to refresh. |

```mermaid
flowchart LR
  T[token source] --> S[service]
  S -- noctalia.http --> B[(api.bitbucket.org)]
  S -- state snapshot --> W[bar widget]
  S -- state snapshot --> P[panel]
  P -- refresh nonce --> S
  P -- xdg-open --> X[browser]
```

## What the bar shows

- Glyph `brand-bitbucket`, plus a count of PRs **waiting on you**. A PR waits on you when you are a reviewer, you are not the author, and you have neither approved nor requested changes.
- Column layout on a vertical bar and row layout on a horizontal bar (`barWidget.isVertical()`).
- The glyph color shows the worst build state of **your own** open PRs:
  - `error` if a build failed
  - `tertiary` if a build is in progress
  - the widget's normal color otherwise
- With no build state, the glyph is `primary` when the count is above 0.
- The count always has the same color as the glyph.
- Other states:

  | State | Shows |
  |---|---|
  | Loading | `…` |
  | Error (any kind) | glyph `alert-triangle` in `error`, text `!` |
  | No token set | glyph `key-off` |
  | Offline | glyph `wifi-off`, last count kept |

- The tooltip has one row per section ("Waiting on you 3", "Your PRs 2"), the time of the last update, and the error text if there is one.
- Widget setting `hide_when_zero` (default false) hides the widget when the count is 0 and there is no error.

## What the panel lists

The panel floats and opens near the click, next to the bar, with `height = "content"` and `max_height = 640`.

- **Header:** title, refresh button, settings button (`noctalia.openSettings()`), close button, and "Updated HH:MM".
- **Sections**, in this order. An empty section is hidden.
  1. **Waiting on you**: reviewer PRs you have not acted on.
  2. **Your pull requests**: PRs you authored.
  3. **Reviewed by you**: reviewer PRs you approved or requested changes on.
- **Each row:**
  - Line 1: the title (one line, cut at the panel width) and a draft badge if the PR is a draft.
  - Line 2: `workspace/repo` and the author.
  - Line 3: your review state, approvals as `n/m reviewers`, a changes-requested count if any, a build glyph (`circle-check`, `circle-x`, `progress`), and the age ("3d").
- **Click a row:** `noctalia.runAsync({ "xdg-open", url })`, then the panel closes. If `xdg-open` is missing, the link goes to the clipboard and a notification says so.
- **States:**
  - No token: a short setup text with the required scopes and an "Open settings" button.
  - Error: a banner with the message and a Retry button. The last good list stays below it.
  - Empty: "No open pull requests".
- **Size cap:** at most 50 rows in each section, then "and N more".
- **Colors:** palette roles only: `primary`, `error`, `tertiary`, `on_surface`, `on_surface_variant`, `surface_container`, `outline_variant`, and `role/alpha` forms. No hex values, so the panel follows the active scheme.

## Accounts

The plugin supports one or more Bitbucket accounts, for example a personal one and a work one. Each account has its own token, its own workspaces, its own request budget (the 1,000 per hour limit is per user), its own backoff and its own errors.

There are two ways to set them up:

- **One account, in the settings window.** The settings from `email` to `repositories` below describe one account named `default`. This is the simplest path for someone with no Nix.
- **Any number of accounts, in a file.** Point `accounts_file` at a JSON file. If `accounts_file` is set, only the file is used and the single-account settings are ignored. One rule, so there is never a question of which account came from where.

```json
[
  { "name": "personal", "token_command": ["secret-tool", "lookup", "service", "bitbucket", "account", "personal"] },
  { "name": "work", "email": "you@example.com", "token_file": "/run/secrets/bitbucket-token-work",
    "workspaces": ["example-team"], "repositories": [] }
]
```

- Keys per account: `name` (required, unique), `email`, `token_command`, `token_env`, `token_file`, `workspaces`, `repositories`.
- A `token` key with the value inline is rejected with the error "put the token in token_file or token_command". The accounts file holds no secrets, so it can live in the Nix store or in a dotfiles repo.
- An invalid file (bad JSON, a missing or duplicate `name`, an unknown key) gives a clear error naming the problem, and no requests are made.

**How several accounts show:**

- Sections merge every account. A PR that two accounts both see appears once, keyed by `repo#id`. It counts as waiting if it waits on any of the accounts.
- With more than one account, line 2 of each row also shows the account name. The bar tooltip has one row per account, with its counts and any error.
- If some accounts fail and others work, the bar shows the count with a `!` after it, and the tooltip names the failing account. The full error state shows only when every account fails.

## Settings (plugin-level)

All defaults are generic. Labels and descriptions live in `translations/en.json`.

| Key | Type | Default | Notes |
|---|---|---|---|
| `accounts_file` | file | `""` | JSON file with one or more accounts (see [Accounts](#accounts)). When set, the next six settings are ignored. |
| `email` | string | `""` | Atlassian account email. If set, the plugin uses Basic auth. If empty, it uses Bearer. |
| `token` | string, `secret = true` | `""` | Last-resort token source. Stored in Noctalia's `settings.toml`. |
| `token_file` | file | `""` | Path to a file that holds only the token. |
| `token_command` | string_list | `[]` | Program and arguments that print the token, for example `["secret-tool", "lookup", "service", "bitbucket"]`. |
| `workspaces` | string_list | `[]` | Workspace slugs to include. Empty means every workspace the token can see. |
| `repositories` | string_list | `[]` | `workspace/repo` entries to scan for review requests. Empty means the most recently updated repos, up to `max_repositories`. |
| `max_repositories` | int, advanced | `25` | Cap on repos scanned for review requests, for each account in each cycle (1 to 100). |
| `refresh_interval` | int | `300` | Seconds between cycles (120 to 3600). |
| `show_waiting` / `show_mine` / `show_reviewed` | bool | `true` | Which sections to fetch and show. |
| `show_builds` | bool | `true` | Fetch build state for your own PRs. |

The settings descriptions name the four scopes the token needs: `read:user:bitbucket`, `read:workspace:bitbucket`, `read:repository:bitbucket`, `read:pullrequest:bitbucket`.

## Token sources

For each account, the service uses the first source that is set:

1. **`token_command`.** Run with `runAsync(argv, cb)`: no shell, 10 s timeout, stdout trimmed.
   - It runs at service start and again after a 401 or a settings change. It does not run on every cycle.
   - A non-zero exit, a timeout or empty output gives the error "token command failed". Only the first stderr line is logged.
2. **An environment variable.** It is `BITBUCKET_API_TOKEN` for the single account from settings. A file account uses `token_env` (no default).
3. **`token_file`.** Read with `noctalia.readFile(noctalia.expandPath(path))`, trimmed, and re-read on the same triggers as the command. A missing or empty file gives "token file unreadable".
4. **The `token` setting.** Single account only.

For every source, the token stays in the service VM's memory. It is never logged, never put in `noctalia.state`, never written to disk, and never passed in a command line. HTTP sends it through `basic_password` or an `Authorization` header.

## Polling and failure behavior

One cycle, run by the service. Steps 1 to 5 run for each account, and the accounts share the 4-request limit on requests in flight:

1. `GET /2.0/user` once per token, cached in memory. The uuid is needed for the queries.
2. `GET /2.0/user/workspaces`, filtered by `workspaces`, cached for 1 hour.
3. If `show_mine` is on: `GET /2.0/workspaces/{ws}/pullrequests/{uuid}?state=OPEN` for each workspace.
4. If `show_waiting` or `show_reviewed` is on:
   - Get the repos from `repositories`, or else from `GET /2.0/repositories/{ws}?sort=-updated_on` (cached for 1 hour, cut to `max_repositories`).
   - For each repo: `GET .../pullrequests?state=OPEN&q=reviewers.uuid="{uuid}"`.
5. If `show_builds` is on: `GET .../pullrequests/{id}/statuses` for your own PRs.
   - The result is cached by commit hash.
   - A final state (`SUCCESSFUL`, `FAILED` or `STOPPED`) for the same hash is not fetched again. Only `INPROGRESS` is checked again.

Every list call uses `pagelen=50`, follows `next`, and asks only for the fields it reads (`fields=...` with `%2Bvalues.participants`).

**Requests and timing:**

- One cycle at a time. Requests in a cycle run with at most 4 in flight.
- A generation counter drops results that arrive after a settings change.
- Each request has a 30 s watchdog, because `noctalia.http` has no timeout. A guard makes sure each callback runs only once.
- The snapshot is published only when the cycle ends, with `status` written last.

**Request budget.** The limit is 1,000 requests per hour per user, shared with your other tools.

- The service counts the requests in each cycle for each account and works out each account's hourly rate at the current interval.
- If any account's rate is above 500 per hour, it stretches the shared interval for the next cycles to fit 500 per hour. It logs that once and shows it in the tooltip.
- Backoff is per account: a 429 on one account doesn't pause the others. While an account is backing off, the cycles skip it and show its last data as stale.
- The defaults (300 s, 25 repos, a few workspaces and PRs) come to about 30 requests per cycle, which is about 360 per hour.

**Errors and backoff.** Response headers are not available, so the service uses its own timers.

| Condition | State shown | Next try |
|---|---|---|
| `status = 0` (no transfer) | offline, last data kept | backoff |
| 429 | "rate limited" | backoff, starting at 15 min |
| 5xx | "Bitbucket error" | backoff |
| 401 | "token rejected". With a command or file source, re-read the token once and retry first. | wait for a settings change or a manual refresh |
| 403 | "missing scope or access", with the four required scopes listed | same as 401 |
| 404 or 410 on `/user` or `/user/workspaces` | "API changed, update the plugin" | same as 401 |
| 404 or 403 on one repo | that repo is skipped and logged once | normal |
| JSON decode failure | "unexpected response" | backoff |

- **Backoff:** the interval doubles on each failure, up to 1 hour. A success resets it.
- **Partial failure:** if one workspace or repo fails, the rest is shown with a warning in the tooltip.

**Idle and lifecycle:**

- **No work while there is nothing to show:** with no token, or with every section off, the service makes no requests and the widget shows the setup or empty state.
- **Offline mode:** if `shell.offline_mode` is true (`noctalia.getSetting`), no requests are made and the state is offline.
- **Suspend and resume:** `onResume()` starts a cycle 10 s after wake, without the backoff.
- **Settings change:** `onConfigChanged()` clears the caches that depend on the changed keys, bumps the generation and starts a cycle.
- **Manual refresh:** the panel increments `state.refresh_requested`. The service watches it and starts a cycle unless one is running or the backoff for a 429 is active.
- **IPC:** `noctalia msg plugin diegobarrosa/bitbucket:service all refresh`.

**Resources:**

- No long-running process. The only processes it starts are the token command (rarely) and `xdg-open` (on click).
- All HTTP goes through `noctalia.http`, never `curl`.
- No files are written.

## Code layout and tests

```
bitbucket/
  plugin.toml  README.md  thumbnail.webp  translations/en.json
  service.luau  bar.luau  panel.luau     -- entries: Noctalia calls only
  lib/cloud.luau      -- URLs, query encoding, response -> PR records (pure)
  lib/model.luau      -- sections, counts, build rollup, age text (pure)
  lib/backoff.luau    -- next delay and budget stretch (pure)
  lib/token.luau      -- source order and output cleanup (pure; I/O passed in)
  lib/accounts.luau   -- settings or accounts file -> validated account list (pure)
  lib/fetch.luau      -- one cycle: request fan-out, watchdog, once-guard, error mapping (host passed in)
tests/
  run.luau  harness.luau  *_spec.luau  fixtures/*.luau
```

- **`lib/` modules** take decoded tables and injected host functions. They do not call `noctalia.*` directly, so the standalone `luau` CLI can test them.
- **Fixtures** are invented Luau tables in the shape of the API: workspace `acme`, users `alice` and `bob`, repos `web` and `api`.
- **Test runner:** `nix shell nixpkgs#luau -c luau tests/run.luau`. A fake host covers `fetch.luau` cases: 401 then re-read, 429 backoff, `status 0`, the watchdog, a double callback, and a stale generation.
- **Before every commit:** `noctalia plugins lint bitbucket`.

## Nix: flake, home-manager module, sops

The plugin repo has a `flake.nix`:

- **`packages.<system>.default`:** copies `bitbucket/` to `$out/bitbucket`, so `$out` works as a Noctalia `path` source.
- **`homeManagerModules.default`:** a generic module that works with any home-manager setup, NixOS or not. It does not depend on sops-nix.

  ```nix
  programs.noctalia-bitbucket = {
    enable = true;
    accounts = {
      personal.tokenCommand = [ "secret-tool" "lookup" "service" "bitbucket" ];
      work = {
        email = "you@example.com";
        tokenFile = config.sops.secrets."bitbucket-token-work".path;  # or any path
        workspaces = [ "example-team" ];
      };
    };
    refreshInterval = 300;
  };
  ```

  - It writes the accounts to a JSON file with `pkgs.writeText` and sets `accounts_file` to it. The file holds names, emails, paths and commands, never a token.
  - Emails in the file end up in the world-readable Nix store. That is fine on a single-user machine. Anyone who minds can set the email through a sops template or leave it out and use Bearer.
  - It adds the package as a `path` source, adds the id to `plugins.enabled`, and writes `plugin_settings."diegobarrosa/bitbucket"`.
  - Each account must set exactly one of `tokenFile`, `tokenCommand` or `tokenEnv`. An assertion checks this.
  - There is no option for a token value, so a token never lands in the Nix store.
- **README examples:** NixOS sops-nix (`/run/secrets/...`), sops-nix's home-manager module, agenix, and plain `secret-tool`.

**On rubi, in nix-config and nix-private-config.** Public nix-config names no account, email or workspace: they all come from the private repo.

- **nix-private-config:**
  - `lib/accounts.nix` gets a fourth account kind, `bitbucket`, next to `claude`, `opencode` and `antigravity`. Account entries may carry `email` and `workspaces`.
  - A work account is declared in `customers/<client>/accounts.nix` (for example `bitbucket.<name> = { email = "..."; workspaces = [ ... ]; };`). Its token sits in that client's `secrets/accounts.yaml` under the key `bitbucket-token-<name>`. It is decrypted to `/run/secrets/bitbucket-token-<name>`.
  - A personal account, if you add one later, uses `personal/secrets/` the same way.
  - A new neutral export, `rubiBitbucketAccounts`, gives `{ <name> = { email, tokenFile, workspaces }; }`, limited to the accounts rubi may use (like `rubiClaudeProfiles`).
  - `modules/account-secrets.nix` already declares one secret per account, with group `hermes` and mode `0440`. For `bitbucket` secrets it uses group `users` and mode `0400` instead: only the shell reads them, and Hermes agents should not.
- **nix-config:** `umbriel/default.nix` imports the module and sets `accounts = privateConfig.rubiBitbucketAccounts or { };`. With no private accounts, the plugin is installed and shows its setup state.
- **You** create each API token and encrypt it with sops. Agents never see the value.
- **Not for this:** the Bitbucket workspace access token in the client's `git.nix` is a different credential, tied to one workspace. It can't read `/2.0/user`, so the plugin does not use it.

**Non-Nix users:**

- Install from the plugin store, or drop the folder into `~/.local/share/noctalia/plugins/`.
- For one account, set the token in Settings → Plugins, or point `token_file` or `token_command` at a secret manager.
- For several accounts, write the JSON accounts file and set `accounts_file`.

## Later

- **Data Center:** a `lib/dc.luau` module behind the same interface as `cloud.luau`, plus a `kind` and `base_url` setting. It would use `GET /rest/api/latest/dashboard/pull-requests` for the lists and `POST /rest/build-status/latest/commits/stats` for builds.
- **Notifications** when a new review request arrives.
- **Persisting the last snapshot**, to show data right after login.

## Decisions (Diego, 2026-12-24)

1. **nix-config input:** `github:diegobarrosaraya/noctalia-bitbucket`. It was a local `git+file:` input until the repo was published on 2026-12-24.
2. **Token location:** work account, following the multi-account pattern in nix-private-config. Several accounts are supported.
3. **Plugin id:** `diegobarrosa/bitbucket`.
4. **Packaging:** the plugin flake's own package and home-manager module. No `pkgs/` file in nix-config.
5. **Scope:** Bitbucket Cloud only in version 1.
