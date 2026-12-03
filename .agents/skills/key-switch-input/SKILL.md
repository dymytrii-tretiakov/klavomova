---
name: key-switch-input
description: Implement or review LayoutFlip macOS input handling, EN and UK layout decisions, AI command protection, or keyboard interaction with correction suggestions.
---

# LayoutFlip input

- Separate key mapping, candidate scoring and protected-token detection from event taps, Accessibility edits and presentation. Keep event callbacks bounded and move spelling and Accessibility requests off the callback path.
- Build an alternate candidate from physical key positions in the configured EN and UK input sources. Evaluate complete words on a plain space. Use explicit language dictionaries and score the evidence before choosing keep, suggest or replace. Retain the literal typed form for local user exceptions.
- Protect slash command prefixes and names in supported AI composers, including custom names and incomplete commands. Preserve the current layout during command entry. Evaluate ordinary text arguments independently. Protect mentions, code spans, paths and flags. If a client turns a command into a chip, invalidate the prior input snapshot.
- Before modifying text, recheck the active editor, selection and exact original range. Skip when the range cannot be verified, during secure entry, or when a pending suggestion has gone stale. Switch the input source only after a confirmed replacement.
- Keep suggestions passive until the user invokes the keyboard panel. Unmodified navigation and submission keys belong to the focused host until the user opens LayoutFlip actions. Preserve a route back to the host field and revalidate the edit afterward.
- Test rules without global input. Verify actual permissions and editor compatibility in a macOS session, starting with TextEdit, Codex desktop and ChatGPT in Chrome. Track false auto-corrections independently from suggestion coverage.
