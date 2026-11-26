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
make run      # build and launch the app
make helper   # install the charge helper (asks for your password)
make test     # run the tests
make previews # render every UI state to previews/*.png
```

Most of the code lives in the `Packages/BatteryCore` Swift package and builds with `swift build`. Views are pure functions of `DashboardState`, so `make previews` shows a change without running the app.

## Pull requests

- Keep each pull request to one change, and add a test when it changes behaviour (`Packages/BatteryCore/Tests`).
- Run `make test` before opening it.
- Changes to the helper (`batteryhelper`, `ChargeControl`) need extra care: it runs as root and writes SMC keys. Explain how you tested it on real hardware and on which Mac.
- Write UI text in plain, short sentences.

By contributing you agree that your work is released under the [MIT License](LICENSE).
