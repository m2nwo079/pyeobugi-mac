# Pyeobugi for macOS

A macOS app that uses the webcam to detect forward head posture and head tilting, helping you keep good posture (Swift, SwiftUI, Apple Vision).
Video, face, and posture measurements never leave the device. Usage history is currently stored only on the device; once server integration is in place, only anonymous events will be sent.

## Download

[Download the latest DMG](https://github.com/m2nwo079/pyeobugi-mac/releases/latest) from the Releases page. It requires macOS 14 or later and runs on both Apple silicon and Intel Macs.

1. Open the DMG and drag `PyeobugiMac.app` into `Applications`.
2. The app is not notarized yet, so macOS blocks it on first launch. Open System Settings, go to Privacy & Security, and click Open Anyway.
3. Allow camera access when asked.

## Getting started

If this is a fresh clone, install the commit-blocking hooks first.

```bash
git config core.hooksPath .githooks
chmod +x .githooks/*
```

See [docs/setup.md](docs/setup.md) for the full setup.

The app font is Pretendard (SIL Open Font License 1.1). The full license text is in [ThirdPartyLicenses/](ThirdPartyLicenses/) and is also bundled with the app.

## Branches

| Branch | Purpose |
| --- | --- |
| `main` | No direct commits or pushes; merge via PR only |
| `feature/*`, `fix/*`, `docs/*`, `chore/*` | Branch from `main`, open a PR into `main` |

We follow GitHub Flow. Releases are marked with `vX.Y.Z` tags on `main`.

## Documentation

| Document | Contents |
| --- | --- |
| [docs/setup.md](docs/setup.md) | Repository and Xcode setup, local server |
| [docs/architecture.md](docs/architecture.md) | Structure, implementation of each feature |
| [docs/detection.md](docs/detection.md) | Vision detection, scoring formula, decision logic |
| [docs/backend-integration.md](docs/backend-integration.md) | API, events, encoding rules |
| [docs/roadmap.md](docs/roadmap.md) | Task order, open decisions |
