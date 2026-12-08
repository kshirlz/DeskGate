# DeskGate (`desk-gate` + `DeskGate.app`)

A native macOS Dynamic Notch desktop-control gatekeeper for **Codex** (Codex Computer Use + `agent-desktop`), **Gemini / Antigravity** (`agent-desktop` + desktop MCP tools), and **Claude Code** (`Bash` `agent-desktop` + MCP tools).

## Architecture

- **Frontend UI (`/Applications/DeskGate.app`)**: Standard macOS SwiftUI Settings app in `/Applications` and Spotlight. Quitting it (`⌘Q`) removes it from the Dock with zero idle background process.
- **CLI & Hook Backend (`~/.local/bin/desk-gate`)**: Symlinked to `DeskGate.app/Contents/MacOS/desk-gate`. Lifecycle hooks invoke it on demand so desktop protection stays active even when the Settings app is closed.

## Build & Install

```bash
./scripts/build-app.sh
desk-gate install-hooks --agent all
desk-gate doctor
```

## UI Inspection & Testing Flows

```bash
# Open Settings (optionally jump straight to a tab)
desk-gate settings
desk-gate settings --tab timing      # general | timing | agents | activity

# Non-destructive HUD state previews (never mutates config.json or active leases)
desk-gate preview prompt --agent Codex
desk-gate preview manual --agent Gemini
desk-gate preview conflict --agent Gemini
desk-gate preview snooze --agent Codex
desk-gate preview active --agent Codex --duration 4
desk-gate preview done --agent Codex
desk-gate preview stopped --agent Codex
desk-gate preview tour               # Cycles through every HUD state automatically

# Override placement for testing without changing config
desk-gate preview prompt --position top-right
desk-gate preview active --position notch --duration 3 --silent

# Full interactive live demo (Request -> Active Ear -> Done Flash)
desk-gate test --agent Codex
```

## What it does

- **Never steals keyboard focus** from what you're typing (uses a non-activating floating macOS glass HUD).
- **Configurable Auto-Countdown or Manual Approval**:
  - `countdown` (default, 5s): counts down with a progress bar so you can lift your hands, or hit **Deny** / **Retry in…**.
  - `manual`: waits for an explicit **Allow Now**, **Retry in…**, or **Deny** click (denies cleanly on timeout).
- **"Retry in…" Snooze (30s / 1m / 2m)**:
  - Collapses to a compact corner pill (`Codex paused · 28s [+30s] [Allow] [Deny]`) while you finish your email.
  - When the snooze ends, it expands back into a fresh countdown/prompt so it never ambushes you.
- **Smart per-turn lease + read-only pass-through**:
  - Read-only `agent-desktop` queries (`snapshot`, `list-windows`, `screenshot`, `find`, `get`, `is`, `status`) pass silently by default (`gateReadOnly: false`).
  - Once approved, subsequent desktop commands in the same agent turn run without re-prompting while showing a compact `● Agent has control [Revoke]` floating pill.
  - Clicking **Revoke** immediately blocks the next desktop action.
- **Automatic "Done" notification**:
  - When the agent's turn finishes (`Stop` hook), DeskGate clears the active pill, plays a subtle chime, and shows a brief toast: `✓ Codex is done — desktop is yours`.

## Usage

```bash
# Open visual settings window
desk-gate settings

# Try a live interactive HUD demo
desk-gate test --agent Codex

# Inspect or update config from CLI
desk-gate status
desk-gate config
desk-gate config set mode manual            # or 'countdown'
desk-gate config set countdownSeconds 8     # 1-60 seconds
desk-gate config set snoozePresets 30,60,120
desk-gate config set gateReadOnly false
desk-gate config set position notch         # notch (default) | top-right | bottom-right
desk-gate config set enabled false          # temporarily bypass gating

# Emergency manual revoke / release
desk-gate revoke
desk-gate release
```

## Config & Hook Files

- Binary: `/Users/kyleshirley/.local/bin/desk-gate`
- Config: `/Users/kyleshirley/.config/desk-gate/config.json`
- Event log: `/Users/kyleshirley/.config/desk-gate/events.log`
- Gemini / Antigravity hooks: `/Users/kyleshirley/.gemini/config/hooks.json`
- Codex hooks: `/Users/kyleshirley/.codex/hooks.json` (run `/hooks` once in Codex to trust the hook)

## Proposed Global Rule Snippet (`~/.codex/AGENTS.md` / `~/.gemini/GEMINI.md`)

```markdown
## Desktop Control (DeskGate)
- Desktop automation (`agent-desktop` and `computer_use`) is gated by `desk-gate`, which warns the user before control begins and notifies them when the turn finishes.
- Prefer read-only inspection (`agent-desktop snapshot`, `list-windows`, `screenshot`) before mutating UI actions, and batch desktop actions in a single turn so the user is only prompted once.
- If a desktop tool call is denied or revoked by `desk-gate`, stop attempting desktop control immediately, tell the user what you need to do on screen, and wait for their confirmation before retrying.
```
