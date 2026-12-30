# User guide

Practise first if you like, on fake files that cannot hurt anything:

    python3 scripts/make-practice.py /tmp/fileweb-practice
    FILEWEB_HOME=/tmp/fileweb-practice build/FileWeb.app/Contents/MacOS/FileWeb --show

## The basics

1. Press **Control-Option-Space**, or click the menu bar icon.
2. Type what you want.
3. Read the slots (action, From, To) and the list. Untick anything to leave it out.
4. Press **Return**.

The first time, macOS asks whether FileWeb may open your Desktop, Documents and Downloads.

Before you type, the bar shows files you pick often or added recently, and things worth tidying.

## Finding

| Type | Gets |
|---|---|
| `resume` | names or tags containing "resume" |
| `"march invoice"` | the exact phrase |
| `pdfs added last week` | by type and date |
| `images from october` | a named month |
| `videos bigger than 500mb` | by size |
| `5 biggest files in downloads` | a count and an order |
| `files not opened in 6 months` | by last use |
| `never opened dmgs` | never used at all |
| `most used documents` | what you pick most |

Return opens the highlighted file. Command-Return shows it in Finder. If nothing matches exactly, close spellings are shown and labelled.

Types: screenshots, screen recordings, images, videos, audio, PDFs, documents, spreadsheets, presentations, archives, installers, code, apps, folders.

## Moving

- `gather screenshots into Screenshots` takes loose screenshots from the Desktop.
- `move pdfs from downloads to Old Papers`
- `move logos to a logo folder inside screenshots`
- `move invoices into projects/client/2026` makes nested folders.

Moving takes only loose items in the source folder, not what is inside its subfolders.

**A folder or its files?** The word "folder" decides:

| Type | Moves |
|---|---|
| `move the recordings folder into Archive` | the folder itself |
| `move all files of the recordings folder into Archive` | what is inside it |
| `move recordings into Archive` | files of that kind |

**Choosing folders without typing:** click **From** or **To** to search your folders, or **Pick a folder** to act on one. Use ↑↓ and Return, or click. **Choose in Finder…** opens the usual macOS chooser.

**Near-miss names:** if you type a name that is almost a folder you have, FileWeb asks whether you meant it, or want a new one.

## Follow-ups

After a command, "them" means those files: `tag them as brand`, `move them to Archive`.

## Tags

- `tag invoice pdfs as finance`
- `find #finance`, or `files tagged finance`
- `remove tag finance from them`

These are ordinary Finder tags. They stay with the file and show in Finder and Spotlight.

## Trash

`trash installers in downloads`, then **Command-Return**. Plain Return does nothing here on purpose. You have to say which files.

## Undo and history

- **Command-Z** with an empty bar undoes the latest action.
- **Command-Y**, or type `history`, lists what moved, from where to where and when. Open a line to see each file, **Show** it in Finder, or **Undo** it.

## Keys

| Key | Does |
|---|---|
| ↑ ↓ then Space | choose a file, tick or untick it |
| Return | do it |
| Command-Return | show in Finder; required for Trash |
| Command-Z | undo |
| Command-Y | history |
| Esc | close the folder search or history, clear, then close |
| Esc during the web | cancel and leave files where they were |
| Click during the web | skip to the end |

## Menu bar

History, undo, animation (Full, Short, Off), **Start threads from real icons** (asks Finder where your desktop icons are), **Open at login**, the version number and Quit. Reduce Motion in System Settings turns the animation off.

## When it says no

FileWeb explains why: a folder into itself, files already there, the same From and To, folders macOS needs, two folders with one name, or something it does not do (rename, copy, compress, print, permanent delete).
