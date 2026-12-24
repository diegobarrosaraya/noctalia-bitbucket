# Plan: Bitbucket pull requests for Noctalia

Implements [spec.md](spec.md). Work on branch `feat/v1` in `~/Projects/Personal/noctalia-bitbucket`, with one commit per task.

**Test command:** `nix shell nixpkgs#luau -c luau tests/run.luau`

**Lint command:** `noctalia plugins lint bitbucket`

**Rule for every task:** write the failing spec first, run it and see it fail, then write the code, then run it again and see it pass.

**`require` constraint, checked with luau 0.748:**

- The `luau` CLI resolves `require("./lib/m")` and rejects `"./lib/m.luau"`. Noctalia needs the `.luau` suffix.
- So `lib/` modules never `require` each other.
- Entries load them as `require("./lib/x.luau")`.
- Tests load them as `require("../bitbucket/lib/x")`.

## Task 1: Skeleton and test harness

1. Add `bitbucket/plugin.toml` with the id, `plugin_api = 48`, the three entries and every setting from the spec. Also set `dependencies = ["xdg-open"]` and tags `bar`, `panel`, `service`, `development`.
2. Add `translations/en.json` with nested keys.
3. Add stub `service.luau`, `bar.luau` and `panel.luau`.
4. Add `tests/harness.luau` with `describe`, `it`, `eq` and `deepEq`, and a non-zero exit on failure. Add `tests/run.luau`.
5. Add `flake.nix` with `devShells.default` (luau), `packages.default`, and a `checks.tests` derivation that runs the tests.
6. Check:
   - `noctalia plugins lint bitbucket` passes.
   - `luau tests/run.luau` runs zero specs and exits 0.
   - `nix flake check` passes.

## Task 2: `lib/cloud.luau`: URLs and parsing

Specs first, against fixtures `fixtures/user.luau`, `workspaces.luau`, `prs_authored.luau`, `prs_review.luau`, `repos.luau`, `statuses.luau`, `error_401.luau` and `error_403.luau`. All data in them is invented.

1. URL builders:
   - The `q` value is percent-encoded.
   - `fields` uses `%2Bvalues.participants`.
   - `pagelen=50`.
   - The workspace filter is applied.
2. `parsePullRequests(page)` returns records: `{ key, id, title, url, repo, author{uuid,name}, created, updated, draft, commit, participants[{uuid, role, approved, state}] }`.
   - Missing optional fields give nil, not an error.
   - `draft` is absent in the fixtures and in the docs check, so it defaults to false.
3. `nextUrl(page)` returns the `next` value, or nil.
4. `parseStatuses` reduces statuses to one state: `FAILED` over `INPROGRESS` over `SUCCESSFUL`. `STOPPED` counts as failed. No statuses gives nil.
5. `parseError(status, body)` returns one of: `offline`, `auth`, `scope`, `rate`, `server`, `gone`, `decode`.
6. Check: the specs pass.

## Task 3: `lib/model.luau`: sections and display

1. `classify(records, myUuid)` returns `waiting`, `mine` and `reviewed`:
   - A PR is deduplicated across the author and reviewer lists by `repo#id`.
   - Your own PR never lands in `waiting`.
   - `changes_requested` counts as acted on.
2. `approvals(pr)` returns `n/m reviewers`, plus a changes-requested count.
3. `worstBuild(mine)` returns the bar glyph color role.
4. `ageText(nowSec, isoString)` returns `5m`, `3h`, `2d` or `6w`. It parses ISO-8601 with a timezone offset.
5. `barView(snapshot)` returns `{ glyph, text, textColor, glyphColor, visible, tooltipRows }` for each state: loading, ok, error, setup and offline.
6. Check: the specs pass.

## Task 4: `lib/backoff.luau`, `lib/token.luau` and `lib/accounts.luau`

1. `backoff.next(prevDelay, kind, interval)`:
   - Doubles the delay, capped at 3600 s.
   - A `rate` failure starts at 900 s.
   - Success returns the interval.
2. `backoff.stretch(requestsInCycle, interval)` returns the interval that keeps the hourly rate at or below 500.
3. `token.pick(config, env)` returns the source kind in the order command, env, file, setting, or `none`.
4. `token.clean(output)` trims the value. An empty result is an error.
5. `accounts.load(config, fileText)` returns the account list:
   - With no `accounts_file`, the single-account settings become one account named `default`.
   - With a file, it is decoded and validated: `name` required and unique, unknown keys rejected, an inline `token` rejected.
   - Errors name the account and the key.
6. Check: the specs pass, including a 429 sequence, a stretch from 25 to 100 repos, and each bad accounts file case.

## Task 5: `lib/fetch.luau`: one cycle with a fake host

The host is passed in as `{ http, now, after, log }`.

1. Run the cycle steps from the spec for each account, with at most 4 requests in flight across all accounts. Follow `next` until there is none.
2. Run a 30 s watchdog on each request, using `host.after`. A once-guard means a late callback after the watchdog fired is ignored.
3. Bump a generation on each cycle and ignore results from an older generation.
4. Cache the user, workspaces and repos (1 h, keyed by token and config), and build state by commit hash.
5. A partial failure gives the result plus `warnings`. A fatal failure gives `{ error = kind }`.
6. Count the requests in each cycle.
7. Specs with the fake host:
   - a happy path across 2 workspaces and 3 repos
   - a 401
   - a 403 on one repo (skipped)
   - a 429
   - `status 0`
   - a watchdog timeout followed by a late callback
   - a stale generation
   - two accounts, one failing with a 429: the other still shows, and only the failing one backs off
   - a PR seen by both accounts appears once
   - a cache hit on the second cycle, which needs fewer requests
8. Check: the specs pass.

## Task 6: `service.luau`

1. Wire `fetch` to the real host:
   - `noctalia.http`, with auth by `basic_username`/`basic_password` or a Bearer header
   - `noctalia.nowMs`
   - timers through the `update()` tick, set with `setUpdateInterval(1000)`. The service tracks the next-run time itself, because the API has no one-shot timer.
2. Load the accounts with `accounts.load` (reading `accounts_file` if set), then each account's token through `token.pick`:
   - The command source uses `runAsync(argv, cb)` with a 10 s timeout.
   - On a 401, re-read once and retry.
3. Publish the snapshot to `noctalia.state` keys `snapshot` and `status`, with `status` written last. The snapshot never holds the token.
4. Handle the lifecycle: `onConfigChanged`, `onResume`, a watch on `refresh_requested`, `onIpc("refresh")`, and the `shell.offline_mode` check.
5. Check:
   - Lint passes.
   - A manual test on rubi with no token shows the setup state, and the log has no warnings.

## Task 7: `bar.luau` and `panel.luau`

1. **Bar:** watch `status`, render `model.barView` with a column on a vertical bar, set the tooltip, and toggle the panel on click. Support `hide_when_zero`.
2. **Panel:**
   - header, sections, rows and states as in the spec
   - `xdg-open` with argv, falling back to `copyToClipboard`
   - the refresh nonce
   - `openSettings`
   - `placement = "attached"`, `open_near_click = true`, `height = "content"`, `max_height = 640`
3. Check: lint passes. The UI is checked in Task 9.

## Task 8: Nix module and README

1. Add `homeManagerModules.default`:
   - options `enable`, `package`, `accounts.<name>.{email, tokenFile, tokenCommand, tokenEnv, workspaces, repositories}`, `maxRepositories`, `refreshInterval`, and the `show*` options
   - the assertion that each account sets exactly one token source
   - writes the accounts JSON with `pkgs.writeText`, then sets `accounts_file` and the rest in `programs.noctalia.settings`
2. Add a `checks.module` that evaluates the module with a stub `programs.noctalia.settings` option and asserts the generated settings.
3. Write `README.md` in the community format: Plugin, Usage, Settings, Requirements and Notes (network calls, the processes it starts, no file writes). Add the Nix and sops examples.
4. Add `thumbnail.webp` at 960x540, made from a phase 4 screenshot (it is a placeholder until then).
5. Check: `nix flake check` passes and the README rules are met.

## Task 9: Verify on rubi (phase 4)

1. Run `ln -s ~/Projects/Personal/noctalia-bitbucket/bitbucket ~/.local/share/noctalia/plugins/bitbucket`, then `noctalia msg plugins enable diegobarrosa/bitbucket`.
2. Add the widget to the bar for the test, using `settings.toml` only and removing it afterwards.
3. Screenshot the bar and the panel with `grim -o eDP-1`.
4. Check the states:
   - no token
   - a wrong token
   - no network (`[shell] offline_mode = true`, then a real network drop)
   - a real token (yours)
5. Check the open items from research: `draft`, the 401 and 403 bodies, Pipelines statuses, and the effect of repo `updated_on`.
6. Run `journalctl --user -t umbriel | grep -i bitbucket`. There must be no warnings.
7. Report what was checked and what was not.

## Task 10: Package on rubi (phase 5), then stop

1. **nix-private-config:**
   - Add `bitbucket` to `supportedAgents` in `lib/accounts.nix` and pass through `email` and `workspaces`.
   - In `modules/account-secrets.nix`, give `bitbucket` secrets group `users` and mode `0400`.
   - Declare the work account in that client's `accounts.nix`.
   - Export `rubiBitbucketAccounts`.
   - You add `bitbucket-token-<name>` to the client's `secrets/accounts.yaml` with `sops`.
   - Check that the private flake still evaluates.
2. **nix-config:**
   - Add the input `git+file:///home/diego/Projects/Personal/noctalia-bitbucket`.
   - Import the module in `umbriel/default.nix`, set `accounts = privateConfig.rubiBitbucketAccounts or { }`, and add the bar widget.
   - Run `nix flake lock --update-input private-config` only after the private commit.
3. Run `nix flake check --no-build` and build `homeConfigurations."diego@rubi".activationPackage` and the rubi toplevel.
4. Commit by path only, after `git status --short`. Do not push.

## Task 11: Hand off (phase 6)

1. Update the vault:
   - `Projects/Personal/nix-config/Configuration/Desktop-Umbriel.md`
   - a concept note on `noctalia.http` limits and per-repo reviewer scans
   - the prompt status in `AI/Prompts/Context/Noctalia Bitbucket Plugin.md`
2. Add the correction to the prompt: the installed Noctalia supports plugin API 3 to 60, not up to 56.
