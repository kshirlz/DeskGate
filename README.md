# DeskGate (`desk-gate`)

A lightweight native macOS desktop-control gatekeeper for **Codex** (Codex Computer Use + `agent-desktop`) and **Gemini / Antigravity** (`agent-desktop` + desktop MCP tools).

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
desk-gate config set position top-right     # top-right | top-center | bottom-right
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
