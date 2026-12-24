# Bitbucket

Shows how many Bitbucket Cloud pull requests wait on your review in the bar, and lists your open pull requests in a panel. Works with one or more accounts.

![Panel](thumbnail.webp)

## Plugin

Id: `diegobarrosa/bitbucket`

| Entry | Kind | What it does |
|---|---|---|
| `service` | service | Reads the token, calls the Bitbucket Cloud API, and shares the result with the other entries. |
| `bar` | bar widget | Shows the number of pull requests waiting on you. The glyph turns red when a build of one of your pull requests failed. A click opens the panel. |
| `panel` | panel | Lists pull requests waiting on you, your own, and the ones you reviewed. A click opens the pull request in the browser. |

Open the panel from a keybinding with `noctalia msg panel-toggle diegobarrosa/bitbucket:panel`.

## Usage

1. Create an API token at Bitbucket, Personal settings, Atlassian account settings, Security, "Create API token with scopes". Choose the Bitbucket app and the scopes `read:user:bitbucket`, `read:workspace:bitbucket`, `read:repository:bitbucket` and `read:pullrequest:bitbucket`. App passwords no longer work.
2. Enable the plugin and add the `bar` widget to a bar.
3. Give the plugin the token in one of these ways, checked in this order:
   - `token_command`: a program that prints it, for example `secret-tool lookup service bitbucket` or `pass show bitbucket`.
   - The environment variable `BITBUCKET_API_TOKEN` of the Noctalia process.
   - `token_file`: a file that holds only the token, for example a sops-nix or agenix secret.
   - `token`: the setting itself. It is stored in Noctalia's `settings.toml`, and `noctalia config export --credentials omit` leaves it out.

For more than one account, write a JSON file and set `accounts_file` to its path:

```json
[
  { "name": "personal", "token_command": ["secret-tool", "lookup", "service", "bitbucket"] },
  { "name": "work", "email": "you@example.com", "token_file": "/run/secrets/bitbucket-token-work", "workspaces": ["example-team"] }
]
```

Each account takes `name` (required), `email`, one of `token_command`, `token_env` or `token_file`, and optional `workspaces` and `repositories`. The file must not contain a token. When `accounts_file` is set, the single-account settings are ignored.

## Settings

| Setting | Default | Meaning |
|---|---|---|
| `accounts_file` | empty | JSON file with one or more accounts, see Usage. |
| `email` | empty | Atlassian account email. With it the token is sent as Basic auth, without it as a Bearer token. |
| `token`, `token_file`, `token_command` | empty | Token sources, see Usage. |
| `workspaces` | empty | Workspace slugs to include. Empty means every workspace the token can see. |
| `repositories` | empty | `workspace/repo` entries to scan for review requests. Empty means the most recently updated ones. |
| `refresh_interval` | 300 | Seconds between refreshes (120 to 3600). |
| `max_repositories` | 25 | Repositories scanned for review requests per account when none are listed. |
| `show_waiting`, `show_mine`, `show_reviewed` | on | Which sections to show. |
| `show_builds` | on | Fetch the build state of your own pull requests. |
| `hide_when_zero` (widget) | off | Hide the widget when nothing waits on you. |

## Requirements

- `xdg-open`, to open a pull request in the browser. Without it the link is copied to the clipboard.
- A tool for `token_command` if you use one, such as `secret-tool` or `pass`.

## IPC

- `noctalia msg plugin diegobarrosa/bitbucket:service all refresh` refreshes now.
- `noctalia msg plugin diegobarrosa/bitbucket:service all dump` writes the current state to the Noctalia log. The state holds no token.

## Notes

- Network: HTTPS requests to `api.bitbucket.org` only, through Noctalia's built-in HTTP client. The token goes in a request header, never in a URL or a command line.
- Processes: the `token_command` program, at start, after a settings change, and once after the token is rejected. `xdg-open` when you click a pull request.
- Files: reads `token_file` and `accounts_file`. Writes nothing.
- The token stays in the memory of the `service` entry. It is not logged and is not shared with the bar or the panel.
- Bitbucket has no API that lists review requests across repositories, so each scanned repository costs one request per refresh. Bitbucket allows 1,000 requests per hour per account. The plugin slows its refresh by itself when a refresh would use more than half of that, and backs off on errors (15 minutes after HTTP 429).
- Bitbucket Cloud only. Bitbucket Data Center is not supported yet.
