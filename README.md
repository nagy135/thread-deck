# thread-deck

A native macOS deck of shortcuts for [T3 Code](https://t3.codes) threads. Each action sends a saved message to one thread, follows that run and shows the reply together with any page the thread made.

Press **⌥⇧T** to open the deck, then a number to run an action. You can close the deck while the thread works. A notification tells you when it finishes, fails or needs an answer. Click it to see the result in the deck, or to answer in T3 Code.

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
| 1–9 | Run that action |
| ↑ ↓ or ⌃J ⌃K | Select |
| ↩ | Run the selected action |
| ⌘O | Open the thread in T3 Code |
| ⌘N, ⌘E | New action, edit the selected one |
| esc or q | Close |

## Actions

To add one, copy a thread link in T3 Code, press **⌘N** in the deck and fill in a name and message. The deck checks that the thread exists before saving. An action can have its own global shortcut, which runs it without opening the deck.

- **Same thread, same context.** By default the message continues the thread, so `rerun` works if the thread knows what to repeat. A busy thread gets it as its next turn.
- **Fresh context.** The thread keeps its history on screen, but the agent starts without it. Write the full request.
- **Waiting threads are left alone.** T3 Code treats a message to a thread with an open question as the answer, so the deck refuses to send one until you have answered.
- **Threads settle themselves.** After a successful run the thread leaves the active list, and the next run brings it back. A thread that failed, has a question or got a new message stays active. T3 Code unpins a thread when it settles. Turn this off per action.
- **Nothing is sent twice.** An action can't start again while its run is going, and a lost connection is reported, never retried.

## Pages

When a thread shows a page, such as a chart, T3 Code saves it as an HTML file on this Mac. The deck shows the newest one from `~/.t3/userdata/attachments` above the reply, with the time it was made. Nothing is uploaded or served. Thread links in a page open T3 Code and other links open your browser.

After you click in a page, digits, Return and q go to the page. Click beside it to use them for the deck again.

T3 Code's command line doesn't report pages, so the deck finds them by file name. A T3 Code update could change that. Threads started by `delegate_task` have shortened file names, so their pages aren't shown.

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
      "shortcut": "ctrl+alt+cmd+1"
    }
  ]
}
```

`thread` takes an ID or a T3 Code link. `fresh` (off by default), `settle` (on by default) and an action's `shortcut` are optional. Shortcuts use `ctrl`, `alt`, `shift` and `cmd`.

## Command line

```sh
thread-deck status              # List actions, their state and whether macOS allows notifications
thread-deck show                # Open the deck
thread-deck run "Weekly recap"  # Run an action
```

## Development

```sh
swift test --parallel                             # Uses a stand-in for t3, never your threads
THREAD_DECK_RENDER=/tmp swift test --filter testRender  # Save pictures of each state
```

The deck uses the `t3 thread` commands `show`, `send` and `settle`.
