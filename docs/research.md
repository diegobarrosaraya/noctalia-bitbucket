# Research notes

Phase 1 findings for the Bitbucket pull request plugin, checked on 2026-12-24. Every fact links to its source.

## Noctalia plugin API (installed 5.6.0)

Source: the Noctalia 5.6.0 source tree, `docs/user/plugins/development/*.mdx`, `docs/plugin-api.json`, and `src/scripting/plugin_api.h` / `src/scripting/luau_host.cpp`. Online copy: https://docs.noctalia.dev/noctalia/plugins/development/

- Supported plugin API levels: 3 to 60 (`kOldestSupportedPluginApiVersion = 3`, `kCurrentPluginApiVersion = 60`). Levels this plugin needs:
  - 22 `module-require`: `require("./lib/x.luau")`.
  - 24 `direct-argv`: `runAsync({ ... }, cb)` without a shell.
  - 42 `panel-content-height`: `height = "content"` panels.
  - 43 `container-color-roles`: `surface_container`, `outline_variant` roles (the community validator requires 43 for them).
  - 47 `secret-setting`: `secret = true` on string settings.
  - 48 `sleep-callbacks`: `onSuspend()` / `onResume()` in a service.
  - So `plugin_api = 48`.
- `noctalia.http(request, cb)`: `request` takes `url`, `method`, `body`, `headers` (array of `"Name: value"`), `basic_username`, `basic_password`, `follow_redirects`, `allow_insecure_tls`. The callback gets only `{ ok, status, body }`, no headers (`luau_host.cpp`, `callHttpCallback`). So `Retry-After` and `X-RateLimit-*` are not readable. The native client keeps credentials out of process command lines. It respects `[shell] offline_mode`.
- `noctalia.runAsync(argv, cb)` returns `{ exitCode, stdout, stderr, timedOut, ... }`. The argv form does no shell parsing. Use it for any value that comes from settings.
- Entries: `[[service]]` (headless, singleton), `[[widget]]` (bar), `[[panel]]`. Entries are separate VMs. They share plain values through `noctalia.state.set/get/watch` (in memory, cleared when the plugin stops).
- A service that defines `onConfigChanged()` keeps its VM across settings edits. Without it, the service restarts.
- Settings: `[[setting]]` at the manifest root is plugin-level and reaches every entry. Labels are translation keys in `translations/en.json`. `getConfig` of an undeclared key logs a warning.
- `secret = true` only marks a value for `noctalia config export --credentials omit|blank`. The value is still stored in `settings.toml`.
- Bar: `barWidget.isVertical()`, `barWidget.render(ui-tree)`, `setTooltip`, `setVisible`. The cross axis is the bar thickness, so keep one control per row on a vertical bar.
- Colors: palette roles (`primary`, `error`, `tertiary`, `on_surface`, `on_surface_variant`, `surface_container`, `outline_variant`) or `role/alpha`.
- Persistent files: `noctalia.pluginDataDir()` (mode 0700). Not needed in version 1.
- No URL opener in the API. `noctalia.openPath` opens files only.

## Reference plugins

Source: https://github.com/noctalia-dev/community-plugins (shallow clone, 2026-12-24).

- `github-prs` ([plugin.toml](https://github.com/noctalia-dev/community-plugins/blob/main/github-prs/plugin.toml)) and `git_companion` ([plugin.toml](https://github.com/noctalia-dev/community-plugins/blob/main/git_companion/plugin.toml)):
  - They use `gh` / `glab` through `runAsync`, not `noctalia.http`, and store no token.
  - They have no tests.
  - A service owns all fetching and publishes a state snapshot. `fetch_status` is written last so watchers see a consistent set.
  - A generation counter drops results that come back after a settings change. A `fetching` flag stops overlapping requests.
  - The bar widget renders a glyph and a count. It uses a column on a vertical bar and opens the panel on click.
  - The panel has a header with refresh and close buttons, a `ui.scroll` with grouped rows, row `onClick` to open the URL, and an error banner with a Retry button.
  - Neither has backoff or rate-limit handling.
- [`todoist-manager`](https://github.com/noctalia-dev/community-plugins/tree/main/todoist-manager) is the only plugin with both `noctalia.http` and a `secret` setting.
  - Token order: environment variable, then `token_file`, then the setting. The token is never logged or published.
  - What its code comments record about `noctalia.http`: `status = 0` means no transfer, the request has no timeout (it uses a 30 s watchdog), and the callback can fire after `http()` returned false (it guards against a second call). It backs off a fixed 10 s on 429.
- [`quickask`](https://github.com/noctalia-dev/community-plugins/tree/main/quickask) reads its key with `secret-tool lookup ...` through argv `runAsync`. This is a precedent for `token_command`.
- URLs open with `noctalia.runAsync({ "xdg-open", url })`. todoist-manager falls back to `copyToClipboard` when `xdg-open` is missing.
- Tests in 58 other plugins:
  - The usual runner is the `luau` CLI with a mock `noctalia` table, for example `jalali_calendar/tests/run.luau`.
  - Modules use a `require` shim, because Noctalia needs the `.luau` suffix and the CLI rejects it.

### Submission rules (community-plugins README, `README_TEMPLATE.md`, `.github/workflows/validate-plugins.yml`)

- **Directory and id:** the directory name equals the part of the id after `/`. Both segments match `^[a-z0-9][a-z0-9._-]*$`.
- **Required files:** `plugin.toml`, `README.md`, `thumbnail.webp` (960x540, under 512 KiB), `translations/en.json`. Translation keys are nested lowercase objects with no dots in a segment.
- **Manifest:** requires `id name version author license icon description dependencies tags`. The description is at most 120 characters. Tags come from a fixed list (`bar`, `panel`, `service`, `development`, `productivity`, `network`, ...).
- **README:** a `# Title`, an intro of at least 8 words, `## Plugin` (the id and every entry id in backticks, plus `noctalia msg panel-toggle <id>:<panel>`), `## Usage`, `## Settings` and `## Requirements`. No HTML and no HTML comments.
- **CI:** `noctalia plugins lint <dir>` plus the official validator (`profile: community`). The validator rejects the retired `surface_variant` and `outline` roles.
- **Code rules:** no obfuscated or generated code. Every network call, file write and spawned process is listed in the PR description.

## Bitbucket Cloud REST API 2.0

Sources: the live OpenAPI spec https://developer.atlassian.com/cloud/bitbucket/swagger.v3.json ("spec") and https://developer.atlassian.com/cloud/bitbucket/rest/intro/ ("intro").

### Removed endpoints (do not use)

- `GET /2.0/pullrequests/{selected_user}` (cross-workspace, PRs by author) returns 404 since 2025-02-20. Source: https://community.atlassian.com/t5/Bitbucket-articles/Reminder-List-pull-requests-for-a-user-API-removal/ba-p/2935311
- CHANGE-2770 removed `GET /2.0/repositories`, `GET /2.0/workspaces` and `GET /2.0/user/permissions/workspaces` on 2026-04-14. Source: https://community.developer.atlassian.com/t/bitbucket-cloud-announcing-end-of-life-for-cross-workspace-apis-timeline-next-steps-and-instructions-for-connect-apps/99972
- App passwords: creation stopped on 2025-09-09 (https://www.atlassian.com/blog/bitbucket/bitbucket-cloud-enters-phase-2-of-app-password-deprecation). They were fully removed on 2026-07-28 (CHANGE-3222, https://community.atlassian.com/forums/Bitbucket-articles/Deprecation-notice-Bitbucket-Cloud-app-password-brownout/bc-p/3249514).

### Endpoints the plugin uses

| Purpose | Endpoint | Scope |
|---|---|---|
| Who am I (uuid) | `GET /2.0/user` | `read:user:bitbucket` |
| My workspaces | `GET /2.0/user/workspaces` | `read:workspace:bitbucket` |
| PRs I authored, per workspace | `GET /2.0/workspaces/{ws}/pullrequests/{uuid}?state=OPEN` | `read:pullrequest:bitbucket` |
| Repos of a workspace | `GET /2.0/repositories/{ws}` (`sort=-updated_on`) | `read:repository:bitbucket` |
| PRs I review, per repo | `GET /2.0/repositories/{ws}/{repo}/pullrequests?state=OPEN&q=reviewers.uuid="{uuid}"` | `read:pullrequest:bitbucket` |
| Build state of a PR | `GET /2.0/repositories/{ws}/{repo}/pullrequests/{id}/statuses` | `read:pullrequest:bitbucket` |

- There is no public endpoint for "PRs I review" across workspaces, or even across one workspace. It costs one request per repository (spec, and the community thread above).
- List responses leave out `participants` and `reviewers`. Add them with `fields=%2Bvalues.participants`. A literal `+` is read as a space, so send it as `%2B`. Source: intro, "Partial responses".
- `participant`: `role` (`PARTICIPANT` or `REVIEWER`), `approved` (bool), `state` (`approved`, `changes_requested` or null), `participated_on`, `user.uuid`. Source: spec.
- `commitstatus.state`: `SUCCESSFUL`, `FAILED`, `INPROGRESS`, `STOPPED`. Source: spec.
- PR web URL: `links.html.href`. Source: spec.
- Paging: follow the opaque `next` URL. `pagelen` is 10 to 100 (PR default 10). Source: intro, "Pagination".
- BBQL `q` values must be URL-encoded. Field names in `q` have no `values.` prefix. Source: intro, "Querying".
- Errors: `{"type":"error","error":{"message": ...}}`. 401 means not authenticated. 403 means no access. Source: intro, "Standardized error responses".

### Authentication

- Use a user API token with scopes. Create it at Account settings, Security, "Create API token with scopes", and pick the Bitbucket app. Source: https://support.atlassian.com/bitbucket-cloud/docs/create-an-api-token/
- Send it as Basic auth with the **Atlassian account email** as username, or as `Authorization: Bearer <token>` without the email. Source: https://support.atlassian.com/bitbucket-cloud/docs/using-api-tokens/
- The token needs an expiry date, at most 1 year. Source: intro.
- Scopes do not imply each other. Source: intro.
- Required scopes: `read:user:bitbucket`, `read:workspace:bitbucket`, `read:repository:bitbucket`, `read:pullrequest:bitbucket`. Not `read:pipeline:bitbucket`: build state comes from PR statuses.
- Workspace, project and repository access tokens are tied to one workspace, so they do not fit a personal view.

### Rate limits

Source: https://support.atlassian.com/bitbucket-cloud/docs/api-request-limits/

- Every `/2.0/repositories/*` call for a user API token counts against **1,000 per hour per user**, over a rolling hour. The count is shared with any other tool using the same account.
- Exceeding it returns 429. Scaled limits and `X-RateLimit-*` headers apply only to access tokens. `Retry-After` is not documented, and Noctalia hides headers anyway.

### Unverified (check with a real token in phase 4)

- Whether `q=reviewers.uuid=...` also works on `/workspaces/{ws}/pullrequests/{uuid}`.
- Whether a repo's `updated_on` changes when a PR opens or updates. If it does, the reviewer scan can skip quiet repos.
- Whether Pipelines results show up as PR statuses (expected).
- The exact 401 and 403 bodies for a bad token and for a missing scope.
- Whether the `draft` field is present on list responses.

## Bitbucket Data Center REST API (11.0)

Source: OpenAPI spec embedded in https://developer.atlassian.com/server/bitbucket/rest/v1100/api-group-dashboard/

- `GET /rest/api/latest/dashboard/pull-requests` lists the current user's PRs across all repos.
  - Params: `role=AUTHOR|REVIEWER|PARTICIPANT`, `state`, `participantStatus`, `order`, `start`, `limit`.
  - Paging: `isLastPage` and `nextPageStart`.
  - `reviewers[].status` is `UNAPPROVED|NEEDS_WORK|APPROVED`. Dates are epoch milliseconds.
- `POST /rest/build-status/latest/commits/stats` returns build counts for many commits in one call. The per-commit list endpoint is deprecated since 7.14.
- Auth: personal HTTP access tokens, as Bearer or as Basic with the username. `PROJECT_READ` plus `REPO_READ` is enough. Source: https://confluence.atlassian.com/bitbucketserver/http-access-tokens-939515499.html
- Rate limiting is off unless an admin enables it. It returns 429, and the page does not document `Retry-After`. Source: https://confluence.atlassian.com/bitbucketserver/improving-instance-stability-with-rate-limiting-976171954.html
- Bitbucket DC is excluded from the 2029 Data Center end of life. Source: https://www.atlassian.com/licensing/data-center-end-of-life

**Decision (Diego, 2026-12-24):** version 1 supports Cloud only. The backend is one module behind a small interface, so a DC module can be added later.

## Open questions

1. Request budget for the reviewer scan. It costs one request per repo per cycle against 1,000 per hour. The spec answers this with a repo cap, cached repo lists and a budget check. Real numbers come in phase 4.
2. nix-config input before the repo is published. A `git+file://` input works on rubi only, so `fetchFromGitHub` needs a published repo.
3. Where the sops-encrypted token lives in nix-private-config: under `personal/secrets/` or under a customer.
