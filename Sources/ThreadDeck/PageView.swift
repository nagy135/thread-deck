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
}
