# thread-deck

A native macOS deck of shortcuts for [T3 Code](https://t3.codes) threads. Each action sends a saved message to one thread, follows that run and shows the reply together with any page the thread made.

Press **⌥⇧T** to open the deck, a number to switch to an action and **R** to refresh it. You can close the deck while the thread works. A notification tells you when it finishes, fails or needs an answer. Click it to see the result in the deck, or to answer in T3 Code.

## Install

Requires macOS 14 or newer, Xcode with Swift 6, and T3 Code with its `t3` command on the same Mac.

```sh
git clone https://github.com/nagy135/thread-deck.git
cd thread-deck
./scripts/install.sh
```

This puts **Thread Deck** in Applications and links the `thread-deck` command into `~/.local/bin`. Run the script again to update. To start it with your Mac, choose **Open at Login** in its menu bar menu. Opening the app again shows or closes the deck, so you can also bind it in a launcher.

## Keys

| Key | Action |
| --- | --- |
| ⌥⇧T | Open or close the deck from any app |
| 1–9 | Show that action |
| R | Refresh: run the selected action again |
| ↑ ↓ or ⌃J ⌃K | Select |
| ⌘O | Open the thread in T3 Code |
| ⌘N, ⌘E | New action, edit the selected one |
| esc or q | Close |

## Actions

To add one, copy a thread link in T3 Code, press **⌘N** in the deck and fill in a name and message. The deck checks that the thread exists before saving. An action can have its own global shortcut, which runs it without opening the deck.

- **You decide when to refresh.** The deck always shows the last output and never runs an action by itself. The ↻ button at the top right and R do the same, and a spinner turns while the thread works. Unfold **Message** to see what it sends.
- **Same thread, same context.** By default the message continues the thread, so `rerun` works if the thread knows what to repeat. A busy thread gets it as its next turn.
- **Fresh context.** The thread keeps its history on screen, but the agent starts without it. Write the full request.
- **Waiting threads are left alone.** T3 Code treats a message to a thread with an open question as the answer, so the deck refuses to send one until you have answered.
- **Threads settle themselves.** After a successful run the thread leaves the active list, and the next run brings it back. A thread that failed, has a question or got a new message stays active. T3 Code unpins a thread when it settles. Turn this off per action.
- **Quiet when you want.** Turn off **Notifications** at the top right of an action and the deck no longer notifies you about it. It also adds “No notifications for this run” to the message, for threads that send their own.
- **Nothing is sent twice.** An action can't start again while its run is going, and a lost connection is reported, never retried.

## Pages

When a thread shows a page, such as a chart, T3 Code saves it as an HTML file on this Mac. The deck shows the newest one from `~/.t3/userdata/attachments` above the reply, with the time it was made. Nothing is uploaded or served. The last page stays until a new one arrives. If a run ends without one, the deck says so and leaves the thread active. A page can also keep itself up to date with its own script, and then you don't need to refresh it. Thread links in a page open T3 Code and other links open your browser.

Pages lie directly on the deck, without a background of their own. This works for every page that uses T3 Code's theme colors, such as `var(--foreground)`, and leaves `html` and `body` without a background.

After you click in a page, the arrow keys scroll it. While you type in one of its text fields, all keys except esc go to the page. Click beside it to use them for the deck again.

T3 Code's command line doesn't report pages, so the deck finds them by file name. A T3 Code update could change that. Threads started by `delegate_task` have shortened file names, so their pages aren't shown.

## Example: Machines

[`apps/machines.py`](apps/machines.py) makes a page with the load, memory and storage of this Mac and every online Linux machine and Mac on your [Tailscale](https://tailscale.com) network. It connects with SSH, only reads and installs nothing. To use it, start a thread, add an action for it and turn on fresh context. A small, fast model is enough. Send this message, with your own path:

```text
Run `python3 ~/Code/thread-deck/apps/machines.py` once. It prints JSON. Show the file at `path` with html_render, using `title` and `height` from the JSON. Then reply with the text of `summary` and nothing else.
```

SSH has to work without a password. The script never accepts an unknown host key, so connect once in a terminal first. Machines that need another user, address or port go in `~/.config/thread-deck/machines.json`, by their Tailscale name:

```json
{
  "server": "admin@server.example.ts.net",
  "homeassistant": "ssh://root@homeassistant.example.ts.net:22222"
}
```

A warning sign appears when the load is above the number of cores, now and over 5 minutes, or when 90% of the memory or 85% of the storage is used.

## Configuration

The deck keeps its settings in `~/.config/thread-deck/config.json` and rereads them each time it opens.

```json
{
  "shortcut": "alt+shift+t",
  "actions": [
    {
      "name": "Weekly recap",
      "thread": "00000000-0000-0000-0000-000000000000",
      "message": "Summarize what changed since last week.",
      "fresh": true,
      "settle": true,
      "notify": true,
      "shortcut": "ctrl+alt+cmd+1"
    }
  ]
}
```

`thread` takes an ID or a T3 Code link. `fresh` (off by default), `settle` and `notify` (on by default) and an action's `shortcut` are optional. Shortcuts use `ctrl`, `alt`, `shift` and `cmd`.

## Command line

```sh
thread-deck status              # List actions, their state and whether macOS allows notifications
thread-deck show                # Open the deck
thread-deck run "Weekly recap"  # Run an action
```

## Development

```sh
python3 -m unittest discover apps                 # Tests the example
swift test --parallel                             # Uses a stand-in for t3, never your threads
THREAD_DECK_RENDER=/tmp swift test --filter testRender  # Save pictures of each state
```

The deck uses the `t3 thread` commands `show`, `send` and `settle`.
