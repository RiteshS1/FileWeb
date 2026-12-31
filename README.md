# FileWeb 🕸️

A file organiser for macOS that you talk to in plain words. Type, check the list, press Enter. When files move, a spider catches them, weaves a web and drops them into the folder.

No AI in the app, no network, and it never reads what is inside your files.

![The command bar with a preview of what will move](docs/images/preview.png)

![Three webs catching a hundred screenshots](docs/images/web.png)

## Why I built this

My Mac was a mess and I kept losing time in it:

- More than two hundred screenshots and a pile of screen recordings loose on the Desktop.
- Downloads full of repeated files and old versions of my resume.
- A projects folder next to all of that, and never the right file when I needed it.

Finder can search and Stacks can group, and macOS lets you choose where screenshots are saved. None of that felt like what I wanted, which was to *say* it: "put these scattered screenshots into one folder", watch it happen, and take it back if it was wrong. I also did not want any tool reading my files to do it, because some of them are private.

So I brainstormed it, tested it, complained a lot, and [Claude Code](https://claude.com/claude-code) wrote it. Claude is a co-author on the commits.

## How I use it

- `gather screenshots into Screenshots` when the Desktop fills up, with screen recordings added in one click.
- `resume` to see every version at once, then open the right one.
- `unused installers older than 3 months` to clear out Downloads.
- History (⌘Y) when I want to know where something went.

Your days are different, so [make it yours](#make-it-yours).

## Install

Needs macOS 14 or later and Apple's Command Line Tools (`xcode-select --install`).

    git clone https://github.com/RiteshS1/FileWeb.git && cd FileWeb
    scripts/bundle.sh && cp -R build/FileWeb.app /Applications/ && open /Applications/FileWeb.app

Open the bar with **Control-Option-Space** or from the menu bar. To update, quit FileWeb first, then pull and run the same command again.

## What you can type

| You want | Type |
|---|---|
| Find | `resume` · `find pdfs added last week` · `5 biggest videos in downloads` |
| Move | `gather screenshots into Screenshots` · `move logos to a logo folder inside screenshots` |
| A folder, or its files | `move the screen recordings folder into screenshots` · `move all files of the screen recordings folder into screenshots` |
| Follow up | `create a folder called brand in projects and move them there` |
| Tag | `tag invoice pdfs as finance` · `find #finance` |
| Clean up | `unused installers older than 3 months` · `trash never opened dmgs` |

The **[user guide](docs/USER_GUIDE.md)** covers every filter, key and flow.

## Privacy

This was the first rule of the project.

- It reads names, sizes, dates, tags and macOS's own metadata (last opened, screenshot flag). It never opens a file to look inside.
- There is no network code, so nothing can leave your Mac.
- Sentences are understood by fixed rules in [`Parser.swift`](Sources/FileWebCore/Parser.swift), not by a model.
- Thumbnails come from macOS Quick Look, on your Mac.
- History and pick counts, which include file paths, stay in `~/Library/Application Support/FileWeb`.

## Safety

- Nothing moves before you press Enter, and you can untick any file.
- Nothing is overwritten (a clash gets a number) and nothing is permanently deleted.
- Every change is written to a history file before it happens, and can be undone.
- A folder name that nearly matches one you have asks first, so a typo does not make a new folder.
- `~/Library`, hidden files and the standard folders themselves are never moved. Searching stays out of code projects and app bundles.

## Make it yours

Fork it and ask your own Claude to fit it to your day. Start Claude Code in the folder and paste something like:

> Read README.md and CONTRIBUTING.md. I use my Mac for ______. My mess is mostly ______ (for example: exported invoices, camera photos, lecture PDFs). Add the words and file kinds I would type for these, and suggestions on the home screen for them. Keep the rules in CONTRIBUTING.md: never read file contents, add no network code, every change undoable, and add a check for each new sentence.

Good places to start:

| To change | Look at |
|---|---|
| The words it understands | `Sources/FileWebCore/Parser.swift` |
| File kinds and extensions | `Sources/FileWebCore/FileItem.swift` |
| Home screen suggestions | `Suggestion` in `Sources/FileWeb/Model.swift` |
| Folders searched by default | `everywhere` in `Sources/FileWebCore/Library.swift` |
| The shortcut | `Sources/FileWeb/App.swift` |
| The web animation | `Sources/FileWeb/WebScene.swift` |

## Built with

Swift 6 and Swift Package Manager (no Xcode needed), SwiftUI in an AppKit panel, Metal for the animation, Spotlight metadata, Quick Look thumbnails and Finder tags. No third-party dependencies.

## Limits

This is an early release.

- English sentences only, following fixed rules. Check the slots and the list before pressing Enter.
- Searching `resume` does not also find files named `CV`.
- Last-opened dates come from Spotlight and can be missing or approximate.
- Not notarised and no automatic updates, so build it yourself.
- The app has been tried on Apple silicon with macOS 26. GitHub also runs the checks and builds it on an Intel Mac with macOS 15, but the app itself has not been used there. macOS 14 is untested.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). [MIT licensed](LICENSE).
