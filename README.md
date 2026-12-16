# tmux agent picker

Yet another agent management tool for tmux, written in bash.

![tmux agent picker popup listing agents by state, with a pane preview](docs/screencap.png)

Press `prefix + a` for a list with the current client pane first, followed by contiguous session groups. Blocked and working groups come next. Other groups sort by when you last used the session. The first row in a group is unindented; additional rows use tree connectors. `Enter` jumps to the pane. `n` opens a zoxide-backed directory picker to switch to or create a session without leaving the popup.

- **See what needs attention** — state, agent, `session:branch` (or `session:window.pane` outside a git checkout), and age in one line per agent.
- **Jump straight to the work** — selecting a row switches your client to that pane and window.
- **Filter or clean up** — `/` filters, `x` kills the window under the cursor, and `X` purges day-old agent windows after one confirmation.
- **Any agent** — pi reports state out of the box; other agents are detected from their process, and any agent can report state with a single command.

## Supported agents

Every agent below is matched by name — as the foreground process name, or as a token in the pane's command line. Agents without state reporting appear as `idle` with an age of `-`; agents with reporting also show `blocked`, `working`, and `done`. pi reports through the bundled extension, so it does not rely on detection.

| Agent | Process detection | Built-in state reporting |
| --- | --- | --- |
| pi | — | ✓ bundled extension |
| claude | ✓ | [✓ hooks](docs/AGENT_SUPPORT.md#claude-code) |
| codex | ✓ | [✓ hooks](docs/AGENT_SUPPORT.md#codex-cli) |
| copilot | ✓ | [✓ hooks](docs/AGENT_SUPPORT.md#github-copilot-cli) |
| agy | ✓ | [✓ hooks](docs/AGENT_SUPPORT.md#agy-antigravity-cli) |
| gemini | ✓ | — |
| aider | ✓ | — |
| opencode | ✓ | — |
| goose | ✓ | — |
| crush | ✓ | — |
| cursor-agent | ✓ | — |

Detection uses a built-in name list. Replace it, add to it, or turn it off:

```tmux
set -g @ap_detect_agents '+my-agent'                      # built-in list plus my-agent
set -g @ap_detect_agents 'claude codex copilot my-agent'  # exactly these names
set -g @ap_detect_agents 'off'                            # no detection
```

A leading `+` adds names to the built-in list. A plain list replaces it, so any default name you leave out stops being detected.

Agents launched from a versioned binary (Claude Code shows up as `2.1.346`) get a useless tmux window name. To name the window `<dir>:<branch>` (just `<dir>` outside git) when an agent session starts, opt in:

```tmux
set -g @ap_rename_windows 'on'
```

The rename runs from the `session` and `stop` hooks, so it needs the hook integration installed. For Claude Code, once the conversation has a title (the `✳ <title>` it writes to the pane title, or one you set with `/rename`), the window takes that title, trimmed to 30 characters, after every turn. Until then it keeps `<dir>:<branch>`. Renaming also turns off tmux's `automatic-rename` for that window, and a manual `tmux rename-window` is overwritten at the next turn.

Only pi and the agents with shipped hook blocks report lifecycle state out of the box. Any other agent can report state by calling `tmux-agent-picker hook` on its lifecycle events — see [docs/AGENT_SUPPORT.md](docs/AGENT_SUPPORT.md).

## Agent integrations

`tmux-agent-picker install` installs, refreshes, reports, and removes the lifecycle integration for the agents you name. Hook configs call the bare `tmux-agent-picker hook <agent> <verb>`, so the installer links the dispatcher at `~/.local/bin/tmux-agent-picker`; that directory must be on `PATH` in whatever environment starts the agent. The installer edits only the selected agents' user-level config, writes readable pretty-printed JSON, preserves unrelated settings, and copies an existing target to `<target>.bak.<timestamp>` before changing it. A repeated install reports `unchanged` and writes nothing.

The first install has to run as `bin/agent-install` from the plugin directory, because that is the command that creates the `PATH` link. After that both forms work:

```sh
bin/agent-install --all                      # first run, from the plugin directory
tmux-agent-picker install --all              # pi, claude, codex, copilot, and agy
tmux-agent-picker install pi claude          # only the named agents
tmux-agent-picker status                     # installed, partial, not installed, missing, or invalid
tmux-agent-picker uninstall --all            # remove only what this checkout installed
```

To put the dispatcher on `PATH` without installing any agent hooks — for example to run `tmux-agent-picker pick` or `tmux-agent-picker status` by hand — run the link on its own:

```sh
bin/agent-install --link
```

`tmux-agent-picker status` lists the link as the `cli` row.

Add `--dry-run` to print the planned changes and `--yes` to skip the confirmation prompt in scripts. The installer needs `jq` for the JSON-based agents and never changes hook trust, sandbox, or permission settings. Each agent needs a restart or reload before it picks up the integration:

| Agent | After installing |
| --- | --- |
| pi | Run `/reload` in pi. |
| Claude Code | Restart Claude Code. |
| Codex CLI | Trust the hooks under `Settings > Hooks`; see [Codex limits](docs/AGENT_SUPPORT.md#codex-cli). |
| Copilot CLI | Restart Copilot. Its sandbox must allow the hook command; see [Copilot limits](docs/AGENT_SUPPORT.md#github-copilot-cli). |
| agy | Confirm `agy plugin list` shows `tmux-agent-picker`. |

For a manual install without the helper, follow the per-agent steps in [docs/AGENT_SUPPORT.md](docs/AGENT_SUPPORT.md).

## Requirements

- tmux with `display-popup` support
- [fzf](https://github.com/junegunn/fzf)
- [zoxide](https://github.com/ajeetdsouza/zoxide) for the `n` directory picker
- [jq](https://jqlang.github.io/jq/) for `tmux-agent-picker install` (optional; needed to install or remove the JSON-based agents)
- `~/.local/bin` on `PATH` so agents can find the `tmux-agent-picker` dispatcher (required for hook-based lifecycle reporting)
- pi for the built-in lifecycle reporting (optional; any agent can report state)

## Install

Install [TPM](https://github.com/tmux-plugins/tpm), then add the plugin above TPM's bootstrap line in `~/.tmux.conf`:

```tmux
set -g @plugin 'justinmklam/tmux-agent-picker'
run '~/.tmux/plugins/tpm/tpm'
```

Reload tmux and press `prefix + I`:

```sh
tmux source-file ~/.tmux.conf
```

TPM does not install the pi extension, so install it separately. From the plugin directory, `bin/agent-install pi` creates the symlink and the dispatcher link, or you can link it by hand:

```sh
plugin_dir=$(tmux show-environment -g TMUX_PLUGIN_MANAGER_PATH | cut -d= -f2-)
ln -s "$plugin_dir/tmux-agent-picker/agents/pi/agent-state.ts" ~/.pi/agent/extensions/agent-state.ts
```

Run `/reload` in pi, then press `prefix + a`.

> TPM normally installs to `~/.tmux/plugins/tmux-agent-picker`. If `TMUX_PLUGIN_MANAGER_PATH` points elsewhere, use that directory instead. For a non-TPM checkout, see [Direct checkout installation](docs/DEVELOPMENT.md#direct-checkout-installation).

## Usage

| Key | Action |
| --- | --- |
| `Enter` | Go to the selected agent or session |
| `j` / `k` or Up/Down | Move down / up; navigation wraps at either end |
| `J` / `K` | Jump to the first row of the next / previous session group; navigation wraps at either end |
| `Ctrl+D` / `Ctrl+U` | Scroll down / up by half a page |
| `n` | Open the directory picker, then switch to or create that session |
| `x` | Kill the window under the cursor; confirms with `y`/`Y` |
| `X` | Kill all day-old agent windows; confirms once with `y`/`Y` |
| `/` | Filter mode; `n`, `x`, `X`, `J`, and `K` type normally there |
| `q` / `Esc` | Close; `Esc` first clears the query and leaves filter mode |

The footer shows the total number of tmux sessions and the number of agent rows. The session count includes sessions without an agent, and filter mode keeps both counts visible. `j`/`k` move one row; `J`/`K` treat each session group as one unit and move to the adjacent group's first row, including when starting from a later row in the group.

`X` uses the same day-age bucket as the age column. A window is eligible only when every visible agent row in it is day-old, so a fresh or still-active sibling pane protects the whole window. It skips the current client's session, windows in sessions attached to any client, and windows with a `blocked` or `working` agent. Session-only rows and detected agents with age `-` are not candidates. `X` asks once before killing; only `y` or `Y` proceeds, and the picker reloads afterward.

### Agent states

| State | Meaning |
| --- | --- |
| `blocked` | Waiting for your permission, answer, or other input |
| `working` | Actively handling a prompt |
| `done` | Finished a turn and needs your attention |
| `idle` | Not running, or a finished agent you already looked at |

Rows put the pane currently active in the client that opened the picker first and keep rows from the same tmux session together. Groups with a `blocked` agent come next, then groups with a `working` agent. The most recently active tmux session comes first within each tier. All other groups share one tier, so a recently used `idle` session can outrank an older `done` session. Within each group, the current pane stays first when present, followed by panes in order of most recent state change (`@ap_since`). The first row is unindented and later rows use `├─` or `└─` tree connectors. Every row remains selectable. Looking at a `done` pane turns it `idle` automatically.

Agents detected from their process appear as `idle` with an age of `-`: the process name proves the agent is running, but it cannot report what it is doing.

The age column shows time since the agent changed state, not since you last used the session. Duration text is coloured by age bucket: hour-scale rows use a light dim, and day-scale rows use a stronger dim so stale agents recede.

## Uninstall

If you installed any agent integration with `tmux-agent-picker install`, remove those entries first:

```sh
tmux-agent-picker uninstall --all
```

Remove the `@plugin` line from `~/.tmux.conf`, then clear the binding and hooks before reloading:

```sh
tmux unbind-key -T prefix a
tmux set-hook -gu 'pane-focus-in[77]'
tmux set-hook -gu 'after-select-pane[77]'
tmux set-hook -gu 'after-select-window[77]'
tmux set-hook -gu 'client-session-changed[77]'
tmux set-environment -gu TMUX_AGENT_PICKER_ROOT
tmux source-file ~/.tmux.conf
rm -f ~/.pi/agent/extensions/agent-state.ts
rm -f ~/.gemini/config/plugins/tmux-agent-picker
rm -f ~/.local/bin/tmux-agent-picker
```

Run `/reload` in pi. Press `prefix + alt + u` in tmux to let TPM remove the plugin directory, or delete it under `$TMUX_PLUGIN_MANAGER_PATH` yourself. Restarting the tmux server also clears the binding, hooks, theme options, and `focus-events`.

## Development

See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for architecture, state reporting, themes, and development workflows, and [docs/AGENT_SUPPORT.md](docs/AGENT_SUPPORT.md) for adding support for other agents.
