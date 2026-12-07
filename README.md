# Lumen — Native macOS Philips Hue Control & Automation

A lightweight, native Swift 6 / SwiftUI macOS app for controlling and automating Philips Hue lights directly over your local network via **CLIP API v2 (HTTPS + Server-Sent Events)** — no cloud account, no Electron, and zero external dependencies.

## Features

- **Menu Bar Panel (works over full-screen apps)**: Non-activating floating panel (`⌘⇧L`) with room toggles, proportional brightness sliders, expandable individual bulbs, room-scoped scenes, **All Off** (`⌃⌥0`), and inline **Quick Settings**.
- **Studio Window**:
  - **Rooms & Lights**: Unified multi-bridge control (Hue Bridge v2 & Bridge Pro), **Proportional vs. Match-All** room dimming, per-light brightness, color swatches, Kelvin temperature slider, multi-stop **Gradient Studio**, and bridge scene recall / creation / deletion.
  - **Automations**: Adaptive 24-hour Circadian curve, live Hue Bridge automations (`behavior_instance`), and Mac-aware automations (webcam active with automatic prior-state restore, Mac sleep/wake & screen lock/unlock).
  - **Activity & Health**: Live CLIP v2 SSE event stream, accessory battery/temperature/motion health, Launch at Login, and one-click JSON bridge configuration backups.
- **CLI & URL Scheme**: Bundled `lumen-cli` (`discover`, `circadian`, `scene`, `room`, `all-off`) and `lumen://` URL routing for Terminal, Raycast, Alfred, or Stream Deck.
- **Local-First Security**: Bridge keys are stored locally with owner-only (`0600`) permissions in `~/Library/Application Support/Lumen/credentials.json` (plus Keychain fallback). All communication stays on your private LAN over HTTPS.

## Requirements

- macOS 14.0+ (Apple Silicon or Intel)
- Swift 6.0+ (Command Line Tools or Xcode)
- One or more Philips Hue Bridges (v2 or Bridge Pro) on your local network

## Build, Test & Install

```bash
# Run unit tests
swift test

# Build release app + CLI, codesign (ad-hoc), and install to /Applications/Lumen.app
./scripts/build-and-install.sh
```

## CLI Usage

```bash
/Applications/Lumen.app/Contents/MacOS/lumen-cli discover
/Applications/Lumen.app/Contents/MacOS/lumen-cli scene "Energize" --room "Living room"
/Applications/Lumen.app/Contents/MacOS/lumen-cli room "Living room" --brightness 60
/Applications/Lumen.app/Contents/MacOS/lumen-cli all-off
```
