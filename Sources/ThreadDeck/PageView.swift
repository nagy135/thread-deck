import SwiftUI
import WebKit

/// Shows a page the thread made. T3 Code saves each one on this Mac as a
/// single file, so nothing has to be served or uploaded.
struct PageView: NSViewRepresentable {
  let page: Page

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> DeckWebView {
    let settings = WKWebViewConfiguration()
    settings.websiteDataStore = .nonPersistent()
    let view = DeckWebView(frame: .zero, configuration: settings)
    view.navigationDelegate = context.coordinator
    view.uiDelegate = context.coordinator
    view.underPageBackgroundColor = .clear
    return view
  }

  func updateNSView(_ view: DeckWebView, context: Context) { context.coordinator.show(page, in: view) }

  @MainActor
  final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    private var shown: Page?
    var openLink: (URL) -> Void = { NSWorkspace.shared.open($0) }

    func show(_ page: Page, in view: WKWebView) {
      guard page != shown else { return }
      shown = page
      (view as? DeckWebView)?.isTyping = false
      let html =
        (try? String(contentsOf: page.file, encoding: .utf8))
        ?? "<p style='font: 13px -apple-system'>T3 Code no longer has this page.</p>"
      // Without a base address the page can't read other files.
      view.loadHTMLString(html, baseURL: nil)
    }

    func webView(
      _ view: WKWebView, decidePolicyFor action: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
      if action.navigationType == .linkActivated, let url = action.request.url {
        if url.scheme == "about" { return .allow }
        follow(url)
        return .cancel
      }
      // Only the page itself loads here. Scripts can't replace it.
      let isPage = action.request.url?.scheme == "about"
      return action.targetFrame?.isMainFrame == false || isPage ? .allow : .cancel
    }

    func webView(
      _ view: WKWebView, createWebViewWith settings: WKWebViewConfiguration,
      for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
      if let url = action.request.url { follow(url) }
      return nil
    }

    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
      guard let page = shown else { return }
      shown = nil
      show(page, in: view)
    }

    private func follow(_ url: URL) {
      let url = ThreadReference.appLink(url.absoluteString) ?? url
      if ["http", "https", "mailto", "t3code"].contains(url.scheme) { openLink(url) }
    }
  }
}

final class DeckWebView: WKWebView {
  // Dragging across a chart must not move the deck.
  override var mouseDownCanMoveWindow: Bool { false }

  /// True while a text field in the page has the focus. Its keys belong to the page.
  var isTyping = false

  /// T3 Code saves pages with its own near-black or white background. Here they
  /// lie on the deck itself. The opaque colors are close to the deck's material,
  /// for the parts of a page that have to cover something.
  private static let look = """
    html:root {
      background: transparent !important;
      padding-inline: 18px !important;
      --background: #282828; --muted-foreground: #a0a0a0;
      --card: color-mix(in srgb, var(--foreground) 6%, var(--background));
      --muted: var(--card); --secondary: var(--card); --code-background: var(--card);
      --popover: color-mix(in srgb, var(--foreground) 10%, var(--background));
      --accent-surface: var(--popover);
      --border: color-mix(in srgb, var(--foreground) 16%, var(--background));
      --input: color-mix(in srgb, var(--foreground) 22%, var(--background));
    }
    @media (prefers-color-scheme: light) {
      html:root { --background: #e6e6e6; --muted-foreground: #5c5c63; }
    }
    """

  override init(frame: CGRect, configuration: WKWebViewConfiguration) {
    let watch = """
      const typing = e => !!e.matches?.('textarea, select, [contenteditable], input:not([type=checkbox], \
      [type=radio], [type=range], [type=button], [type=submit], [type=reset], [type=color], [type=file])')
      const tell = value => webkit.messageHandlers.typing.postMessage(value)
      addEventListener('focusin', e => tell(typing(e.target)), true)
      addEventListener('focusout', () => tell(false), true)
      """
    let content = configuration.userContentController
    // A separate world, so the page itself can't see or call this.
    content.addUserScript(
      WKUserScript(
        source: watch, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient))
    content.addUserScript(
      WKUserScript(
        source: """
          const look = document.createElement('style')
          look.textContent = `\(Self.look)`
          document.documentElement.append(look)
          """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
    super.init(frame: frame, configuration: configuration)
    // Web views on the Mac have no public setting for this.
    setValue(false, forKey: "drawsBackground")
    content.add(TypingWatcher(self), contentWorld: .defaultClient, name: "typing")
  }

  required init?(coder: NSCoder) { fatalError("Not used") }
}

/// The page's settings keep this object, so it must not keep the page.
private final class TypingWatcher: NSObject, WKScriptMessageHandler {
  private weak var view: DeckWebView?
  init(_ view: DeckWebView) { self.view = view }

  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    view?.isTyping = message.body as? Bool ?? false
  }
}
