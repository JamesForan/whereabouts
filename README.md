# Whereabouts

Every open window, grouped by workspace, as a plain text list in the Omarchy menu style. Tap a key, see where everything is, start typing to narrow it down, jump to it.

![Whereabouts listing windows grouped by workspace, with dimmed off-screen windows and an empty workspace](preview.png)

Made for the moment a window you were just using seems to have vanished: it's behind a maximized window, scrolled off-screen in the scrolling layout, or on a workspace that moved to another monitor when you unplugged it.

## Features

- Every workspace with its windows listed underneath, including the scratchpad and other special workspaces.
- Each workspace header shows its monitor, its layout (dwindle or scrolling), and the shortcut that takes you there, including special workspaces toggled by a script (`special-toggle <name>`, `quake-app <name>`).
- Windows you can't currently see are dimmed: covered by a fullscreen or maximized window, or scrolled off the edge of the screen.
- Empty workspaces between used ones show as dimmed "empty" lines, so the numbering never skips.
- Works with Omarchy 4.5's per-monitor workspaces: each screen's workspaces are listed as its own 1–10, labelled with the screen, with the SUPER + number that reaches them from that screen.
- Terminals running tmux show the session name and how many tmux windows it has.
- Updates live while open. Change a layout, move windows or switch workspace with your usual shortcuts and the list follows.
- Start typing to filter: "ample" leaves just Amplenote, "brave yt" finds the Brave window on YouTube. Every word has to appear in the app, window title, workspace name or monitor. Enter goes to the first match.
- Below the windows, the search also offers your keybindings by description ("Shortcuts": "notes" finds a drop-down that isn't open, "quick" finds 1Password Quick Access) and installed apps ("Open", ranked as in the Omarchy menu). Enter runs or launches them, so the list doubles as a launcher.
- Number keys show a single workspace.
- Uses the menu colours and font of your current Omarchy theme.

## Requirements

- Omarchy with Omarchy Shell plugin support (tested with Omarchy 4 and Hyprland 0.56).
- `jq` (ships with Omarchy).
- Optional: `tmux`, for session names and window counts.

## Install

```bash
omarchy plugin add https://github.com/JamesForan/whereabouts.git --enable
```

Then add a key binding to `~/.config/hypr/bindings.lua`. To open it with a tap of SUPER on its own (press and release, no other key):

```lua
o.bind("SUPER + Super_L", "Whereabouts", "omarchy-shell shell toggle jamesforan.whereabouts", { release = true })
```

It's a release binding, so SUPER + anything else still works as normal. If you'd rather use a regular shortcut, check `omarchy menu keybindings --print` for a free one first:

```lua
o.bind("SUPER + O", "Whereabouts", "omarchy-shell shell toggle jamesforan.whereabouts")
```

Hyprland reloads the binding when you save the file. You can also open it from a terminal:

```bash
omarchy-shell shell toggle jamesforan.whereabouts
```

To open it with a search already typed, pass it as JSON:

```bash
omarchy-shell shell toggle jamesforan.whereabouts '{"query": "ample"}'
```

## Keys

| Key | Action |
| --- | --- |
| Letters, words | Filter windows by app, title, workspace or monitor; also lists matching shortcuts and apps |
| Backspace | Delete the last letter (with nothing typed: show all workspaces) |
| 1–9 | Show only that workspace (on every screen, with per-monitor workspaces) (before you've typed any letters). Text typed after it searches that workspace, or everything when nothing there matches ("1password") |
| 0 | Show all workspaces again |
| ↑ ↓, Tab, Ctrl+J/K, Ctrl+N/P | Move between rows |
| Enter, click | Go to that window, run that shortcut or open that app |
| Shift+Enter | Send the window, app, or app-launching shortcut (YouTube, ChatGPT…) somewhere: press a workspace number, or S for the scratchpad, and you stay where you are. With per-monitor workspaces the numbers are the focused screen's; click a chip to send to another screen's workspace. Apps and those shortcuts are moved as their window appears; other shortcuts just run |
| Ctrl+Shift+Enter | The same, and go there with it |
| Esc | Clear the search, then the workspace filter, then close |
| Click outside the card, on any monitor | Close |
| Your toggle key | Close |

Going to a dimmed window brings it into view: it takes over from a maximized window, or the scrolling layout scrolls to it.

## Notes

- Browsers only tell the compositor the active tab's title, so tab counts aren't shown.
- Shortcut hints come from Omarchy's keybinding list (`omarchy menu keybindings --print`). A special workspace toggled by your own script is found from the script's command line (`special-toggle <name>`, `quake-app <name>`) or, failing that, from a bind described as a drop-down that names the workspace ("Drop-down terminal").
- Window rows use Nerd Font icons for common apps (browsers, VS Code, terminals, Spotify, Slack, file managers) and a generic icon for the rest.
- This plugin runs inside the Omarchy Shell process. Review the source before installing any plugin.

## Remove

Remove the key binding from `~/.config/hypr/bindings.lua`, then:

```bash
omarchy plugin remove jamesforan.whereabouts
```

## Development

The repository root is the plugin folder:

- `manifest.json`: plugin manifest (an `overlay`, kept loaded between uses).
- `Overlay.qml`: the list UI.
- `window-list`: Bash and jq script that reads Hyprland and prints the grouped windows as JSON (`window-list focus <address>` focuses a window). Run it directly to see the data.
- `tests/`: recorded Hyprland state for a few monitor setups and the JSON `window-list` should print for each. `tests/run` checks them with stubbed `hyprctl`, `tmux`, `ps` and `omarchy`, so it doesn't touch your session. After an intended output change, `tests/run --update` rewrites the expected files; review the diff before committing.

`tests/qml/run` loads the overlay in Quickshell with the real Omarchy shell modules and feeds it each fixture (it needs a Wayland session, never opens the overlay, and skips without one).

`tests/all` runs every check: `omarchy plugin validate`, the fixtures, Omarchy's `textFormat` scan for `Text` elements (vendored from Omarchy's own tests), and the QML load. Install it as a pre-push hook with `ln -s ../../tests/all .git/hooks/pre-push`. For local testing, copy the three files to `~/.config/omarchy/plugins/jamesforan.whereabouts/`, run `omarchy-shell shell rescanPlugins` and `omarchy plugin enable jamesforan.whereabouts`. The overlay stays loaded, so restart the shell (`omarchy restart shell`) after editing `Overlay.qml`. Edits to `window-list` apply on the next open.

## License

MIT
