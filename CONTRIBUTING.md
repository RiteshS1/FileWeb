# Contributing

    swift run FileWebChecks            # tests; works without Xcode
    swift run -c release FileWebChecks --bench   # time searches of your folders (read-only)
    scripts/bundle.sh                  # universal build/FileWeb.app

## Layout

- `Sources/FileWebCore`: no UI. `Parser` (sentence to `Query`), `Engine` (`Query` to `Plan`), `Library` (scanning), `Mover` (the only code that changes files).
- `Sources/FileWeb`: the menu bar app, the bar and the Metal animation.

## Rules

- Never read file contents, and add no network code.
- Every change to a file goes through `Mover`, and must be undoable.
- A parser change needs a check in `ParserChecks.swift` with the exact sentence.

## Try it without touching your files

    python3 scripts/make-practice.py /tmp/fileweb-practice   # must not exist yet
    FILEWEB_HOME=/tmp/fileweb-practice build/FileWeb.app/Contents/MacOS/FileWeb

In practice mode only, `--show`, `--script "a; b"`, `--demo`, `--snapshot <dir>` and `--window <png>` drive the app for testing (see `Developer.swift`).
