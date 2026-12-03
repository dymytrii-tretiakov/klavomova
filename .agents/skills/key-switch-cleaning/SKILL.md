---
name: key-switch-cleaning
description: Implement or review LayoutFlip Cleaning Mode, its macOS input filter, full-screen countdown, or typed unlock interaction.
---

# LayoutFlip Cleaning Mode

- Treat the feature as temporary input suppression for cleaning the machine. Keep system session authentication under macOS.
- Preserve the agreed defaults: a 60-second countdown with 30- and 120-second options, a dedicated screen, and the typed English word `unlock`. Complete the early exit on Return. Consume the command and its submission event internally. Neither audio capture nor speech recognition is part of the interaction.
- Scope any active event filter to the current cleaning session. Pause correction, suggestions and ordinary shortcuts during cleaning. Use a monotonic deadline and a cleanup path that restores input even when the overlay is unavailable.
- Check the active filter before showing the locked state. End the session on filter failure, sleep, session changes or expiry. Verify pointer movement, clicks, scroll and gestures on hardware and document the coverage of system-reserved events.
- Keep the countdown and unlock matching in Core, macOS event and display lifetimes in Platform, and presentation in UI. Exercise expiry and cleanup with a test clock before live input-filter testing.
