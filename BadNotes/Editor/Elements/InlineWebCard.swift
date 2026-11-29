import UIKit
import WebKit

/// A sibling of the note canvas, so web gestures never reach the editor's ink recognizers.
final class WebCardViewport: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

final class InlineWebCard: UIView, WKNavigationDelegate, WKUIDelegate, UIGestureRecognizerDelegate {
    static let inset: CGFloat = 6

    let anchor: NoteAnchor
    private let web: WKWebView
    private let address = UILabel()
    private let back = UIButton(type: .system)
    private let forward = UIButton(type: .system)
    private let notice = UILabel()

    private let toolbar = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let selectCard: () -> Void
    var editingEdges = false
    var contentOnly = false {
        didSet {
            toolbar.isHidden = contentOnly || bounds.width < 160 || bounds.height < 76
            web.isOpaque = !contentOnly
            web.backgroundColor = contentOnly ? .clear : .systemBackground
            backgroundColor = web.backgroundColor
            layer.cornerRadius = contentOnly ? 0 : 12
        }
    }

    init(anchor: NoteAnchor, select: @escaping () -> Void) {
        selectCard = select
        self.anchor = anchor
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init(frame: .zero)
        clipsToBounds = true
        layer.cornerRadius = 12
        backgroundColor = .systemBackground
        web.navigationDelegate = self
        web.uiDelegate = self

        let press = UILongPressGestureRecognizer(target: self, action: #selector(selectFromWeb(_:)))
        press.cancelsTouchesInView = false
        press.delegate = self
        addGestureRecognizer(press)
        let buttons = UIStackView()
        buttons.axis = .horizontal
        buttons.alignment = .fill
        buttons.translatesAutoresizingMaskIntoConstraints = false
        toolbar.contentView.addSubview(buttons)

        configure(back, icon: "chevron.left", label: "뒤로") { [weak self] in self?.web.goBack() }
        configure(forward, icon: "chevron.right", label: "앞으로") { [weak self] in self?.web.goForward() }
        let reload = UIButton(type: .system)
        configure(reload, icon: "arrow.clockwise", label: "새로고침") { [weak self] in self?.reload() }
        let dismiss = UIButton(type: .system)
        configure(dismiss, icon: "ellipsis", label: "웹 카드 메뉴", action: select)
        address.font = .preferredFont(forTextStyle: .caption1)
        address.textColor = .secondaryLabel
        address.lineBreakMode = .byTruncatingMiddle
        address.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for view in [back, forward, address, reload, dismiss] as [UIView] { buttons.addArrangedSubview(view) }
        NSLayoutConstraint.activate([
            buttons.leadingAnchor.constraint(equalTo: toolbar.contentView.leadingAnchor, constant: 2),
            buttons.trailingAnchor.constraint(equalTo: toolbar.contentView.trailingAnchor, constant: -2),
            buttons.topAnchor.constraint(equalTo: toolbar.contentView.topAnchor),
            buttons.bottomAnchor.constraint(equalTo: toolbar.contentView.bottomAnchor),
            toolbar.heightAnchor.constraint(lessThanOrEqualToConstant: 38)
        ])

        let height = toolbar.heightAnchor.constraint(equalToConstant: 38)
        height.priority = .defaultHigh
        height.isActive = true
        let content = UIStackView(arrangedSubviews: [toolbar, web])
        content.axis = .vertical
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        notice.numberOfLines = 0
        notice.textAlignment = .center
        notice.font = .preferredFont(forTextStyle: .footnote)
        notice.textColor = .secondaryLabel
        notice.backgroundColor = .systemBackground
        notice.isHidden = true
        notice.translatesAutoresizingMaskIntoConstraints = false
        addSubview(notice)
        NSLayoutConstraint.activate([
            notice.leadingAnchor.constraint(equalTo: web.leadingAnchor, constant: 8),
            notice.trailingAnchor.constraint(equalTo: web.trailingAnchor, constant: -8),
            notice.centerYAnchor.constraint(equalTo: web.centerYAnchor)
        ])
        load()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        toolbar.isHidden = contentOnly || bounds.width < 160 || bounds.height < 76
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    @objc private func selectFromWeb(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began { selectCard() }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if editingEdges && !bounds.insetBy(dx: 14, dy: 14).contains(point) { return false }
        return super.point(inside: point, with: event)
    }

    func stop() {
        web.stopLoading()
        web.navigationDelegate = nil
        web.uiDelegate = nil
    }

    private func configure(_ button: UIButton, icon: String, label: String, action: @escaping () -> Void) {
        button.setImage(UIImage(systemName: icon), for: .normal)
        button.accessibilityLabel = label
        button.widthAnchor.constraint(equalToConstant: 35).isActive = true
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    }

    private func load() {
        notice.isHidden = true
        if let source = anchor.webSource {
            web.loadHTMLString(source.document, baseURL: nil)
        } else if let url = anchor.webURL {
            web.load(URLRequest(url: url))
        } else {
            showError("올바른 HTTPS 주소가 아니에요.")
        }
        updateToolbar()
    }

    func reload() {
        if let url = web.url, WebCardSource.allows(url) {
            notice.isHidden = true
            web.reload()
        } else { load() }
    }

    private func updateToolbar() {
        back.isEnabled = web.canGoBack
        forward.isEnabled = web.canGoForward
        address.text = web.url?.host ?? anchor.webURL?.host ?? "직접 만든 페이지"
    }

    private func showError(_ message: String) {
        notice.text = message
        notice.isHidden = false
        updateToolbar()
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        if WebCardSource.allows(url) || (anchor.webSource != nil && url.absoluteString == "about:blank") {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
            if navigationAction.targetFrame?.isMainFrame != false { showError("이 링크는 웹 카드에서 열 수 없어요.") }
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url, WebCardSource.allows(url) {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = dialog(message, frame: frame)
        alert.addAction(UIAlertAction(title: "확인", style: .default) { _ in completionHandler() })
        if !present(alert) { completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = dialog(message, frame: frame)
        alert.addAction(UIAlertAction(title: "취소", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "확인", style: .default) { _ in completionHandler(true) })
        if !present(alert) { completionHandler(false) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let alert = dialog(prompt, frame: frame)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "취소", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "확인", style: .default) { [weak alert] _ in
            completionHandler(alert?.textFields?.first?.text)
        })
        if !present(alert) { completionHandler(nil) }
    }

    private func dialog(_ message: String, frame: WKFrameInfo) -> UIAlertController {
        UIAlertController(title: frame.request.url?.host ?? "웹 카드",
                          message: String(message.prefix(1200)), preferredStyle: .alert)
    }

    private func present(_ alert: UIAlertController) -> Bool {
        guard window != nil, !isHidden, superview?.isHidden == false else { return false }
        var responder = next
        while let current = responder {
            if let controller = current as? UIViewController {
                guard controller.presentedViewController == nil else { return false }
                controller.present(alert, animated: true)
                return true
            }
            responder = current.next
        }
        return false
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        notice.isHidden = true
        updateToolbar()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { updateToolbar() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { updateToolbar() }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        showNavigationError(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        showNavigationError(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        showError("페이지가 멈췄어요. 새로고침을 눌러 주세요.")
    }

    #if DEBUG
    func evaluateForTesting(_ script: String) async throws -> Any? {
        try await web.evaluateJavaScript(script)
    }
    #endif

    private func showNavigationError(_ error: Error) {
        let error = error as NSError
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return }
        showError("페이지를 불러오지 못했어요. 새로고침을 눌러 주세요.")
    }
}
