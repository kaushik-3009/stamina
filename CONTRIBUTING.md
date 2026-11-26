# Contributing to Stamina

Thanks for helping. Bug reports, ideas and pull requests are all welcome.

## Reporting a problem

Open an issue with:

- your Mac model and macOS version,
- what you expected and what happened,
- the output of `stamina status` (Terminal), if charge control is involved.

Battery readings differ a lot between Mac models, so the model matters.

## Building

You need an Apple silicon Mac, the Xcode command-line tools and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The full Xcode app is optional.

```bash
make run              # build the app with xcodebuild and launch it
make helper           # build and install the charge helper (asks for your password)
make test             # run the test suite
make previews         # render every UI state to previews/*.png
make icon             # regenerate the app icon and website logo renders
make release          # Developer ID build, notarize, staple (see docs/LAUNCH.md)
Tools/package.sh      # DMG + Sparkle appcast into website/, then push to publish
```

Most of the code lives in the `Packages/BatteryCore` Swift package and builds with `swift build`. Views are pure functions of `DashboardState`, so `make previews` shows a change without running the app.

Diagnostics for SMC, IOReport and the helper:

```bash
make diag && Packages/BatteryCore/.build/release/btdiag helper status
```

## Repository layout

| Path | What it is |
|---|---|
| `App/` | App target (menu bar scene, Battery Report window, Shortcuts intents, Sparkle updater) and the WidgetKit extension |
| `Packages/BatteryCore/Sources/BatteryCore` | Readers, history store, insights, predictions, report builder, alerts |
| `Packages/BatteryCore/Sources/BatteryUI` | SwiftUI views and the live model |
| `Packages/BatteryCore/Sources/ChargeControl` | Charge config and the pure charge policy |
| `Packages/BatteryCore/Sources/batteryhelper` | Privileged helper daemon |
| `Packages/BatteryCore/Sources/stamina` | The `stamina` command-line tool (shipped in the app) |
| `Packages/BatteryCore/Sources/btdiag` | Diagnostics CLI for SMC, IOReport and the helper |
| `Packages/BatteryCore/Sources/uipreview` | Renders UI states to PNG without Xcode |
| `Tools/` | Icon and diagram generators, helper install, embed/sign, release, Sparkle scripts |
| `website/` | The website, plain HTML and CSS |
| `docs/images/` | README images and the architecture diagram (`Tools/diagram/render.sh`) |
| `docs/LAUNCH.md` | Release checklist |
| `PLAN.md` | Roadmap, findings and progress |

## Website

`website/` has no build step. It is live at https://stamina-mac.vercel.app and redeploys on every push to `main` (the root `vercel.json` serves `website/`). Preview it locally with:

```bash
python3 -m http.server 8765 -d website
```

## Pull requests

- Keep each pull request to one change, and add a test when it changes behaviour (`Packages/BatteryCore/Tests`).
- Run `make test` before opening it.
- Changes to the helper (`batteryhelper`, `ChargeControl`) need extra care: it runs as root and writes SMC keys. Explain how you tested it on real hardware and on which Mac.
- Write UI text in plain, short sentences.

By contributing you agree that your work is released under the [MIT License](LICENSE).
