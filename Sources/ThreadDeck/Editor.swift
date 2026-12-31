import SwiftUI

struct Editor: View {
  @ObservedObject var deck: Deck
  let isNew: Bool
  @State private var confirmingDelete = false
  @State private var isSaving = false
  @FocusState private var focus: Field?

  private enum Field { case name, thread, message }

  private var draft: Binding<Action> {
    Binding(
      get: { deck.draft ?? Action(name: "", thread: "", message: "") },
      set: { if deck.draft != nil { deck.draft = $0 } })
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(isNew ? "New action" : "Edit action").font(.system(size: 19, weight: .semibold))
      Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 14) {
        GridRow {
          label("Name")
          TextField("Thread runtimes", text: draft.name).focused($focus, equals: .name)
        }
        GridRow {
          label("Thread")
          TextField("Paste a T3 Code thread link or ID", text: draft.thread)
            .focused($focus, equals: .thread)
        }
        GridRow {
          label("Message")
          TextEditor(text: draft.message).focused($focus, equals: .message)
            .font(.system(size: 13, design: .monospaced)).scrollContentBackground(.hidden)
            .padding(6).frame(height: 96)
            .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.15)))
        }
        GridRow {
          label("Context")
          VStack(alignment: .leading, spacing: 4) {
            Toggle("Start with fresh context", isOn: draft.fresh)
            Text(
              "The thread forgets earlier messages, so write the full request. A message like “rerun” won’t work."
            )
            .font(.callout).foregroundStyle(.secondary)
          }
        }
        GridRow {
          label("When done")
          Toggle("Settle the thread", isOn: draft.settle)
            .help("The next run brings it back. A thread that failed or has a question stays active.")
        }
        GridRow {
          label("Shortcut")
          HStack {
            Button(shortcutTitle) { deck.isRecording.toggle() }
            if draft.wrappedValue.shortcut != nil, !deck.isRecording {
              Button("Remove") { draft.wrappedValue.shortcut = nil }
                .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            Text("Optional. Runs the action from any app.").font(.callout).foregroundStyle(.secondary)
          }
        }
      }
      .textFieldStyle(.roundedBorder)
      if let problem = deck.draftProblem {
        Text(problem).foregroundStyle(.red).textSelection(.enabled).lineLimit(3)
      }
      Spacer(minLength: 0)
      HStack {
        if !isNew {
          Button(confirmingDelete ? "Click again to delete" : "Delete action", role: .destructive) {
            if confirmingDelete { deck.deleteDraft() } else { confirmingDelete = true }
          }
        }
        Spacer()
        Button("Cancel") { deck.edit(nil) }
        Button(isSaving ? "Checking thread…" : "Save") {
          isSaving = true
          Task {
            await deck.saveDraft()
            isSaving = false
          }
        }
        .buttonStyle(.borderedProminent).disabled(isSaving)
      }
      .controlSize(.large)
    }
    .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .onAppear { focus = .name }
  }

  private var shortcutTitle: String {
    if deck.isRecording { return "Press a shortcut…" }
    guard let key = draft.wrappedValue.shortcut, let shortcut = try? Shortcut(key) else {
      return "Record shortcut"
    }
    return shortcut.caps.joined()
  }

  private func label(_ text: String) -> some View {
    Text(text).foregroundStyle(.secondary).frame(width: 70, alignment: .trailing).padding(.top, 3)
  }
}
