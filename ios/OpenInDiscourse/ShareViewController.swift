import UIKit
import UniformTypeIdentifiers

/// Forwards a shared web page to the app as `discourse://open?url=<page>`.
/// The app validates the request and decides what to show.
final class ShareViewController: UIViewController {
  private static let queryValueAllowed = CharacterSet(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
  )

  private var started = false

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear
  }

  // The responder chain reaches UIApplication only once the view is in a window.
  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard !started else { return }
    started = true
    loadSharedPage { [weak self] page in
      guard let self else { return }
      guard let page, let request = Self.openRequest(for: page) else {
        self.cancel()
        return
      }
      self.openContainingApp(request) { opened in
        if opened {
          self.extensionContext?.completeRequest(returningItems: nil)
        } else {
          self.cancel()
        }
      }
    }
  }

  private func loadSharedPage(_ completion: @escaping (URL?) -> Void) {
    let type = UTType.url.identifier
    let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
    guard
      let provider = items.lazy
        .flatMap({ $0.attachments ?? [] })
        .first(where: { $0.hasItemConformingToTypeIdentifier(type) })
    else {
      completion(nil)
      return
    }
    provider.loadItem(forTypeIdentifier: type) { item, _ in
      DispatchQueue.main.async { completion(item as? URL) }
    }
  }

  // Encodes everything outside RFC 3986's unreserved set, so the page keeps
  // its own `&`, `=`, `#` and `+`: URLComponents leaves `+` bare, and Dart
  // reads a bare `+` in a query as a space.
  private static func openRequest(for page: URL) -> URL? {
    guard let scheme = page.scheme?.lowercased(), scheme == "http" || scheme == "https",
      let value = page.absoluteString.addingPercentEncoding(withAllowedCharacters: queryValueAllowed)
    else { return nil }
    return URL(string: "discourse://open?url=\(value)")
  }

  // UIApplication.open(_:options:completionHandler:) is unavailable to
  // extensions at compile time, and the openURL: selector stopped working in
  // iOS 18, so the shared UIApplication found on the responder chain is sent
  // openURL:options:completionHandler: through the Objective-C runtime.
  private func openContainingApp(_ url: URL, completion: @escaping (Bool) -> Void) {
    typealias OpenURL = @convention(c) (
      AnyObject, Selector, NSURL, NSDictionary, @escaping @convention(block) (Bool) -> Void
    ) -> Void
    let selector = NSSelectorFromString("openURL:options:completionHandler:")
    var responder: UIResponder? = self
    while let current = responder {
      if current is UIApplication, current.responds(to: selector) {
        let open = unsafeBitCast(current.method(for: selector), to: OpenURL.self)
        open(current, selector, url as NSURL, NSDictionary()) { opened in
          DispatchQueue.main.async { completion(opened) }
        }
        return
      }
      responder = current.next
    }
    completion(false)
  }

  private func cancel() {
    extensionContext?.cancelRequest(
      withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
    )
  }
}
