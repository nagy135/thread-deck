# thread-deck

A native macOS deck of shortcuts for [T3 Code](https://t3.codes) threads. Each action sends a saved message to one thread, follows that run and shows the reply.

Press **⌥⇧T** to open the deck, then a number to run an action. You can close the deck while the thread works. A notification tells you when it finishes, fails or needs an answer, and clicking it opens the thread.

## Install

Requires macOS 14 or newer, Xcode with Swift 6, and T3 Code with its `t3` command on the same Mac.

```sh
git clone https://github.com/nagy135/thread-deck.git
cd thread-deck
./scripts/install.sh
```

This puts **Thread Deck** in Applications and links the `thread-deck` command into `~/.local/bin`. Run the script again to update. To start it with your Mac, choose **Open at Login** in its menu bar menu.

## Keys

| Key | Action |
| --- | --- |
| ⌥⇧T | Open or close the deck from any app |
| 1–9 | Run that action |
| ↑ ↓ or ⌃J ⌃K | Select |
| ↩ | Run the selected action |
| ⌘O | Open the thread in T3 Code |
| ⌘N, ⌘E | New action, edit the selected one |
| esc | Close |

## Actions

To add one, copy a thread link in T3 Code, press **⌘N** in the deck and fill in a name and message. The deck checks that the thread exists before saving. An action can have its own global shortcut, which runs it without opening the deck.

- **Same thread, same context.** By default the message continues the thread, so `rerun` works if the thread knows what to repeat. A busy thread gets it as its next turn.
- **Fresh context.** The thread keeps its history on screen, but the agent starts without it. Write the full request.
- **Waiting threads are left alone.** T3 Code treats a message to a thread with an open question as the answer, so the deck refuses to send one until you have answered.
- **Nothing is sent twice.** An action can't start again while its run is going, and a lost connection is reported, never retried.

Replies appear as text. Charts and other visuals are only in T3 Code.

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
      "shortcut": "ctrl+alt+cmd+1"
    }
  ]
}
```

`thread` takes an ID or a T3 Code link. `fresh` and an action's `shortcut` are optional. Shortcuts use `ctrl`, `alt`, `shift` and `cmd`.

## Command line

```sh
thread-deck status              # List actions and their state
thread-deck show                # Open the deck
thread-deck run "Weekly recap"  # Run an action
```

## Development

```sh
swift test --parallel                             # Uses a stand-in for t3, never your threads
THREAD_DECK_RENDER=/tmp swift test --filter testRender  # Save pictures of each state
```

The deck uses only the `t3 thread show` and `t3 thread send` commands.
