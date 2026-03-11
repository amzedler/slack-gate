# Slack Gate

A mindful typing gate for Slack, built with [Hammerspoon](https://www.hammerspoon.org). Adds friction-based behavior change to help you stay focused during work hours.

When you switch to Slack during scheduled focus windows, Slack Gate shows a fullscreen overlay with a countdown timer, rotating observations about focus and context-switching, and optionally requires you to state your intent before entering.

## Features

- **Escalating friction tiers** — early sessions get a short 10s pause; later sessions require 30s + a written intent
- **Schedule-aware** — only active during configurable weekday windows (default: 10:30am–1pm, 2–5pm ET)
- **Menubar widget** — shows time since last Slack visit, session count, and override stats
- **Override tracking** — classifies interruptions (DM, catch-up, habit) for self-awareness
- **Focus goal** — set a goal from the menubar; it appears on the gate as a reminder
- **Full-screen Space support** — overlay follows Slack across Spaces and full-screen mode
- **Keyboard blocking** — keystrokes are swallowed while the gate is active
- **Optional Slack DND** — automatically snoozes Slack notifications via the API
- **Pause/stop** — easily pause for 10 minutes or stop entirely from the menubar

## Requirements

- macOS
- [Hammerspoon](https://www.hammerspoon.org) (free, open source)
- Accessibility permission for Hammerspoon (System Settings → Privacy & Security → Accessibility)

## Installation

1. Install Hammerspoon if you haven't already: https://www.hammerspoon.org
2. Copy `slack_gate.lua` to `~/.hammerspoon/`
3. Add the following to your `~/.hammerspoon/init.lua`:

```lua
local slackGate = require("slack_gate")
slackGate.start()
```

4. Reload Hammerspoon config (click the Hammerspoon menubar icon → Reload Config)

## Configuration

Edit the `CFG` table at the top of `slack_gate.lua` to customize:

- `unlock_secs` — how long the keyboard stays unlocked after passing the gate (default: 60s)
- `tiers` — escalating friction levels per session number
- `schedule_tz` / `schedule_windows` — when the gate is active
- `slack_token` / `dnd_snooze_mins` — optional Slack DND integration

## License

MIT
