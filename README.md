# SessionBar

See every Claude Code session running on your Mac, and which one needs you.

![SessionBar in the menu bar](docs/menu.png)

It works with Claude Code in both the **desktop app** and the **terminal (CLI)**.

**You don't need a Touch Bar.** SessionBar lives in the menu bar on any Mac. If your MacBook Pro has a Touch Bar, it shows up there too.

![SessionBar on the Touch Bar](docs/touch-bar.png)

There's a short visual tour in [SessionBar.pdf](docs/SessionBar.pdf).

## What it works with

| Claude Code in | Listed | Clicking a session |
|---|---|---|
| Claude desktop app | Yes | Opens that session |
| Terminal (CLI) | Yes | Brings the terminal app forward; you pick the tab |
| Cloud sessions | No | |

Ordinary Claude chats aren't listed, only Claude Code sessions. CLI previews can be shorter, because the desktop app saves a summary of each turn and the CLI doesn't. For the same reason, a CLI session turns orange when it's waiting on a prompt, but not when it finishes by asking something in plain text.

## Install

You need macOS 13 or later and Apple's Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/omarrayan-svg/SessionBar.git
cd SessionBar
./build.sh --install
```

This builds the app, puts it in `~/Applications` and opens it. To start it with your Mac, choose **Open at Login** from its menu.

## Use

| | Means |
|---|---|
| Orange | The session needs you: a question, an approval, or a next step |
| Blue | Claude is working |
| Green | Finished and ready for you |

- **Click a session** to go to it.
- **Clear List** hides what's there now. A session returns when it starts, finishes or needs you. Clearing never stops a session.
- **On the Touch Bar**, tap the ✳︎ button, swipe through the sessions, and tap one to open it.

## Good to know

- **Private.** SessionBar only reads files on your Mac (`~/.claude` and the Claude app's session records). It makes no network requests.
- **It can break.** Those files, and the calls that put it on the Touch Bar, aren't documented by Anthropic or Apple, so an update may need a fix here.
- **One Touch Bar button at a time.** macOS shows a single third-party button in the Control Strip, so SessionBar hides those of other apps while it runs.

## Develop

Plain Swift and AppKit, no dependencies. `./build.sh` builds the app. Run it with `--demo` for made-up sessions, or `--list` to print what it sees.

To uninstall, turn off Open at Login, quit, and delete `~/Applications/SessionBar.app`.

SessionBar is an unofficial project, not affiliated with Anthropic or Apple.

## License

[MIT](LICENSE)
