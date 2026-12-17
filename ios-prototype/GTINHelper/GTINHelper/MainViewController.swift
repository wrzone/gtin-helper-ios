import UIKit
import WebKit
import UniformTypeIdentifiers

/// Главный экран: вкладки с WKWebView, мост window.AndroidGtinHelper,
/// заполнение GTIN, импорт/экспорт базы. Порт Android-версии.
class MainViewController: UIViewController {

    static let baseKey = "gtin_base"
    static let settingsKey = "dev_settings"
    static let orderNumbersKey = "order_numbers_raw"
    static let defaultStartURL = "https://mk.kontur.ru/"

    private let defaults = UserDefaults.standard
    private var tabs: [WKWebView] = []
    private var currentIndex = 0
    private var counterButton: UIButton!
    private var fillButton: UIButton!
    private var autofillRunning = false

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = "GTIN Helper"
        ensureBaseLoaded()
        ensureDefaultSettings()
        setupNavigationItems()
        setupFillButton()
        setupZoomControls()
        addTab(url: currentSettings()["startUrl"] as? String ?? MainViewController.defaultStartURL, switchTo: true)
    }

    // MARK: - Зум

    private var zoomStack: UIStackView!

    /// Плавающие кнопки масштаба в левом нижнем углу.
    private func setupZoomControls() {
        let zoomOut = makeZoomButton(title: "A−", action: #selector(zoomOut))
        let zoomIn = makeZoomButton(title: "A+", action: #selector(zoomIn))
        zoomStack = UIStackView(arrangedSubviews: [zoomOut, zoomIn])
        zoomStack.axis = .horizontal
        zoomStack.spacing = 10
        zoomStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(zoomStack)
        NSLayoutConstraint.activate([
            zoomStack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            zoomStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16)
        ])
    }

    private func makeZoomButton(title: String, action: Selector) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.setTitleColor(.white, for: .normal)
        b.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.9)
        b.layer.cornerRadius = 22
        b.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 44).isActive = true
        b.heightAnchor.constraint(equalToConstant: 44).isActive = true
        b.addTarget(self, action: action, for: .touchUpInside)
        return b
    }

    @objc private func zoomIn() { adjustZoom(1.25) }
    @objc private func zoomOut() { adjustZoom(0.8) }

    private func adjustZoom(_ factor: CGFloat) {
        guard let webView = currentWebView else { return }
        let sv = webView.scrollView
        let newScale = min(max(sv.zoomScale * factor, sv.minimumZoomScale), sv.maximumZoomScale)
        guard newScale != sv.zoomScale else { return }
        sv.setZoomScale(newScale, animated: true)
        toast("Масштаб: \(Int(round(newScale * 100)))%")
    }

    /// Подгонка масштаба под ширину экрана: страница верстается под 1280 CSS px,
    /// а экран показывает её целиком (на iPhone XR ≈ 32%). Вызывается после загрузки.
    private func applyInitialScale(to webView: WKWebView) {
        let layoutWidth: CGFloat = 1280
        let viewWidth = webView.bounds.width
        guard viewWidth > 0 else { return }
        let fit = viewWidth / layoutWidth
        let sv = webView.scrollView
        sv.minimumZoomScale = max(0.25, fit)
        sv.maximumZoomScale = 3.0
        sv.setZoomScale(fit, animated: false)
        sv.contentOffset = .zero
    }

    private func setupNavigationItems() {
        let newTab = UIBarButtonItem(barButtonSystemItem: .add, target: self, action: #selector(promptNewTab))
        let prev = UIBarButtonItem(image: UIImage(systemName: "chevron.left"), style: .plain,
                                   target: self, action: #selector(prevTab))
        let next = UIBarButtonItem(image: UIImage(systemName: "chevron.right"), style: .plain,
                                   target: self, action: #selector(nextTab))
        let shipment = UIBarButtonItem(title: "🚚", style: .plain, target: self, action: #selector(openShipment))
        navigationItem.leftBarButtonItems = [newTab, prev, next, shipment]

        let menu = UIMenu(children: [
            UIAction(title: "Обновить") { [weak self] _ in self?.currentWebView?.reload() },
            UIAction(title: "Автозаполнение фоновых") { [weak self] _ in self?.runAutoFillBackground() },
            UIAction(title: "Отправить все в Диадок") { [weak self] _ in self?.runSendDiadocBackground() },
            UIAction(title: "Номера заказов") { [weak self] _ in self?.promptOrderNumbers() },
            UIAction(title: "Импорт базы") { [weak self] _ in self?.promptImportBase() },
            UIAction(title: "Поделиться базой") { [weak self] _ in self?.shareBase() },
            UIAction(title: "Дев. настройки") { [weak self] _ in self?.openSettings() },
            UIAction(title: "Очистить помощника") { [weak self] _ in self?.clearHelperMarks() }
        ])
        let menuButton = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"),
                                         menu: menu)
        // Назад/вперёд по истории страницы: на iPhone системной кнопки нет.
        let backButton = UIBarButtonItem(image: UIImage(systemName: "arrow.left"), style: .plain,
                                         target: self, action: #selector(navBack))
        let forwardButton = UIBarButtonItem(image: UIImage(systemName: "arrow.right"), style: .plain,
                                            target: self, action: #selector(navForward))
        navigationItem.rightBarButtonItems = [menuButton, forwardButton, backButton]

        counterButton = UIButton(type: .system)
        counterButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        counterButton.addTarget(self, action: #selector(showBackgroundTabs), for: .touchUpInside)
        navigationItem.titleView = counterButton
        updateCounter()
    }

    private func setupFillButton() {
        fillButton = UIButton(type: .system)
        fillButton.setTitle("Заполнить", for: .normal)
        fillButton.setTitleColor(.white, for: .normal)
        fillButton.backgroundColor = .systemBlue
        fillButton.layer.cornerRadius = 26
        fillButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        fillButton.contentEdgeInsets = UIEdgeInsets(top: 0, left: 20, bottom: 0, right: 20)
        fillButton.translatesAutoresizingMaskIntoConstraints = false
        fillButton.addTarget(self, action: #selector(runFill), for: .touchUpInside)
        view.addSubview(fillButton)
        NSLayoutConstraint.activate([
            fillButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            fillButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            fillButton.heightAnchor.constraint(equalToConstant: 52)
        ])
    }

    // MARK: - Tabs

    private var currentWebView: WKWebView? {
        guard tabs.indices.contains(currentIndex) else { return nil }
        return tabs[currentIndex]
    }

    private func makeWebView(url: String) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "toast")
        config.userContentController.add(self, name: "saveBase")
        config.userContentController.add(self, name: "linkLongPress")
        config.userContentController.add(self, name: "openBackground")
        let webView = WKWebView(frame: view.bounds, configuration: config)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.navigationDelegate = self
        webView.uiDelegate = self
        // Нативный предпросмотр ссылки по долгому тапу мешает нашему меню.
        webView.allowsLinkPreview = false
        webView.customUserAgent = "Mozilla/5.0 (Windows NT 11.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
        webView.load(URLRequest(url: URL(string: url) ?? URL(string: MainViewController.defaultStartURL)!))
        return webView
    }

    private func addTab(url: String, switchTo: Bool) {
        let webView = makeWebView(url: url)
        view.insertSubview(webView, belowSubview: fillButton)
        tabs.append(webView)
        if switchTo { switchToTab(tabs.count - 1) }
        updateCounter()
    }

    private func switchToTab(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        currentIndex = index
        for (i, tab) in tabs.enumerated() { tab.isHidden = (i != index) }
        updateCounter()
    }

    private func closeTab(at index: Int) {
        guard tabs.count > 1, tabs.indices.contains(index) else { return }
        let webView = tabs.remove(at: index)
        webView.removeFromSuperview()
        if currentIndex >= tabs.count { currentIndex = tabs.count - 1 }
        if index < currentIndex { currentIndex -= 1 }
        switchToTab(currentIndex)
    }

    @objc private func navBack() {
        guard let wv = currentWebView else { return }
        if wv.canGoBack { wv.goBack() } else { toast("Некуда возвращаться") }
    }

    @objc private func navForward() {
        guard let wv = currentWebView else { return }
        if wv.canGoForward { wv.goForward() } else { toast("Вперёд истории нет") }
    }

    // ---- Номера заказов: жёлтая подсветка ссылок на странице маркировки ----
    // Текст сообщения хранится в UserDefaults; подсветку выполняет модуль
    // window.__gtinOrdersMarks внутри страницы (android_page_bridge.js).
    @objc private func promptOrderNumbers() {
        let alert = UIAlertController(title: "Номера заказов",
                                      message: "Вставьте сообщение с номерами заказов как есть, без редактирования.",
                                      preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = "Сообщение с номерами заказов"
            tf.text = self.defaults.string(forKey: MainViewController.orderNumbersKey)
        }
        alert.addAction(UIAlertAction(title: "Подсветить", style: .default) { [weak self] _ in
            guard let self else { return }
            let raw = alert.textFields?.first?.text ?? ""
            self.defaults.set(raw, forKey: MainViewController.orderNumbersKey)
            guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                self.toast("В сообщении не найдено номеров")
                return
            }
            self.evaluateInAllTabs(
                "if(window.__gtinOrdersMarks)window.__gtinOrdersMarks.setNumbersFromText(\(self.quoteJS(raw)));")
            self.toast("Подсветка номеров обновлена")
        })
        alert.addAction(UIAlertAction(title: "Очистить", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.defaults.removeObject(forKey: MainViewController.orderNumbersKey)
            self.evaluateInAllTabs("if(window.__gtinOrdersMarks)window.__gtinOrdersMarks.clearNumbers();")
            self.toast("Подсветка номеров снята")
        })
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        present(alert, animated: true)
    }

    private func evaluateInAllTabs(_ js: String) {
        for tab in tabs { tab.evaluateJavaScript(js) }
    }

    @objc private func prevTab() {
        guard tabs.count > 1 else { return }
        switchToTab(currentIndex == 0 ? tabs.count - 1 : currentIndex - 1)
    }

    @objc private func nextTab() {
        guard tabs.count > 1 else { return }
        switchToTab(currentIndex == tabs.count - 1 ? 0 : currentIndex + 1)
    }

    private func updateCounter() {
        let background = max(0, tabs.count - 1)
        counterButton?.setTitle("\(background) фоновых", for: .normal)
    }

    @objc private func promptNewTab() {
        let alert = UIAlertController(title: "Новая вкладка", message: nil, preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = "https://…"
            tf.text = self.currentSettings()["startUrl"] as? String ?? MainViewController.defaultStartURL
        }
        alert.addAction(UIAlertAction(title: "Открыть", style: .default) { [weak self] _ in
            guard let self = self else { return }
            var url = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespaces) ?? ""
            if url.isEmpty { url = MainViewController.defaultStartURL }
            if !url.lowercased().hasPrefix("http") { url = "https://" + url }
            self.addTab(url: url, switchTo: true)
        })
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        present(alert, animated: true)
    }

    @objc private func showBackgroundTabs() {
        guard tabs.count > 1 else { toast("Нет фоновых вкладок"); return }
        let alert = UIAlertController(title: "Фоновые вкладки", message: nil, preferredStyle: .actionSheet)
        for i in 1..<tabs.count {
            let title = "Вкладка \(i): \(tabs[i].url?.absoluteString ?? "")"
            alert.addAction(UIAlertAction(title: String(title.prefix(80)), style: .default) { [weak self] _ in
                self?.switchToTab(i)
            })
        }
        alert.addAction(UIAlertAction(title: "Закрыть все", style: .destructive) { [weak self] _ in
            guard let self = self else { return }
            while self.tabs.count > 1 { self.closeTab(at: self.tabs.count - 1) }
        })
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        present(alert, animated: true)
    }

    // MARK: - Заполнение

    @objc private func runFill() {
        currentWebView?.evaluateJavaScript(
            "if (window.gtinAndroidFill) { window.gtinAndroidFill(); } else { console.log('gtinAndroidFill not found'); }")
    }

    private func runAutoFillBackground() {
        guard tabs.count > 1, !autofillRunning else {
            if tabs.count <= 1 { toast("Нет фоновых вкладок") }
            return
        }
        autofillRunning = true
        let targets = tabs.indices.filter { $0 != currentIndex }
        autoFillStep(Array(targets), step: 0)
    }

    private func autoFillStep(_ targets: [Int], step: Int) {
        guard step < targets.count else {
            autofillRunning = false
            toast("Автозаполнение фоновых вкладок завершено")
            return
        }
        switchToTab(targets[step])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.runFill()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                self?.autoFillStep(targets, step: step + 1)
            }
        }
    }

    // MARK: - Отправка в Диадок по фоновым вкладкам

    private var diadocRunning = false

    /// Как в браузерном расширении после массового заполнения: на каждой
    /// фоновой вкладке внутри страницы выполняется «Далее» → «Отправить в
    /// Диадок» → подтверждение «Заменить и продолжить» (window.gtinAndroidSendDiadoc).
    private func runSendDiadocBackground() {
        guard tabs.count > 1, !diadocRunning else {
            if tabs.count <= 1 { toast("Нет фоновых вкладок") }
            return
        }
        let alert = UIAlertController(
            title: "Отправить в Диадок",
            message: "Будет обработано фоновых вкладок: \(tabs.count - 1). На каждой нажимается «Далее», затем «Отправить в Диадок» и подтверждается предупреждение «Заменить и продолжить», если оно появится.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Отправить", style: .default) { [weak self] _ in
            guard let self else { return }
            self.diadocRunning = true
            let targets = self.tabs.indices.filter { $0 != self.currentIndex }
            self.diadocStep(Array(targets), step: 0)
        })
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        present(alert, animated: true)
    }

    private func diadocStep(_ targets: [Int], step: Int) {
        guard step < targets.count else {
            diadocRunning = false
            toast("Отправка в Диадок завершена")
            return
        }
        switchToTab(targets[step])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.currentWebView?.evaluateJavaScript(
                "if (window.gtinAndroidSendDiadoc) { window.gtinAndroidSendDiadoc(); } else { console.log('gtinAndroidSendDiadoc not found'); }")
            // «Далее» 2с + ожидание предупреждения 4с + запас
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) {
                self?.diadocStep(targets, step: step + 1)
            }
        }
    }

    @objc private func openShipment() {
        let js = """
        (function() {
          let link = document.querySelector('a[href*="/warehouses/"][href*="/shipment/"]');
          if (!link) link = document.querySelector('[data-navigation-id="shipment"] a');
          if (!link) {
            const all = Array.from(document.querySelectorAll('a'));
            link = all.find(a => /Отгрузк[аи]/i.test(a.textContent.trim()));
          }
          if (link) { link.click(); return 'clicked'; }
          return 'not found';
        })();
        """
        currentWebView?.evaluateJavaScript(js) { [weak self] result, _ in
            if let value = result as? String, value == "not found" {
                self?.toast("Кнопка Отгрузка не найдена")
            }
        }
    }

    // MARK: - Мост (window.AndroidGtinHelper)

    private func bridgeShim() -> String {
        let base = defaults.string(forKey: MainViewController.baseKey) ?? "{}"
        let settings = defaults.string(forKey: MainViewController.settingsKey) ?? "{}"
        return """
        window.AndroidGtinHelper = {
          getBaseJson: function() { return \(quoteJS(base)); },
          getSettingsJson: function() { return \(quoteJS(settings)); },
          toast: function(m) { window.webkit.messageHandlers.toast.postMessage(String(m)); },
          log: function(m) { console.log('[GTIN iOS] ' + m); },
          findGtin: function() { return ''; },
          saveBase: function(j) { window.webkit.messageHandlers.saveBase.postMessage(String(j)); }
        };
        """
    }

    private func quoteJS(_ s: String) -> String {
        var out = "\""
        for ch in s {
            switch ch {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default: out.append(ch)
            }
        }
        return out + "\""
    }

    private func contextMenuScript() -> String {
        return """
        (function() {
          if (window.__gtinContextMenuActive) return;
          window.__gtinContextMenuActive = true;
          if (!window.__gtinBackgroundLinks) window.__gtinBackgroundLinks = new Set();
          // Нативный предпросмотр и выделение по долгому тапу отключены:
          // тап по ссылке сразу открывает её в фоновой вкладке.
          const style = document.createElement('style');
          style.textContent = 'a, a * { -webkit-touch-callout: none; -webkit-user-select: none; }';
          (document.head || document.documentElement).appendChild(style);
          window.__gtinApplyBackgroundMarks = function() {
            if (!window.__gtinBackgroundLinks || window.__gtinBackgroundLinks.size === 0) return;
            document.querySelectorAll('a[href]').forEach(a => {
              if (window.__gtinBackgroundLinks.has(a.href)) {
                a.style.backgroundColor = '#90ee90';
                a.style.outline = '2px solid #228b22';
              }
            });
          };
          window.__gtinMarkBackgroundLink = function(href) {
            window.__gtinBackgroundLinks.add(href);
            window.__gtinApplyBackgroundMarks();
          };
          window.__gtinClearBackgroundMarks = function() {
            if (window.__gtinBackgroundLinks) window.__gtinBackgroundLinks.clear();
            document.querySelectorAll('a[href]').forEach(a => {
              a.style.backgroundColor = '';
              a.style.outline = '';
            });
          };
          // Тап по ссылке документа отгрузки: вместо перехода — фоновая вкладка.
          // Остальные ссылки работают обычно. Программные клики (isTrusted=false,
          // кнопка Отгрузка и fill) не перехватываются.
          let bgPattern = '/shipment/enrichment/';
          try {
            const s = JSON.parse(window.AndroidGtinHelper.getSettingsJson());
            if (s.backgroundLinkPattern) bgPattern = s.backgroundLinkPattern;
          } catch (e) {}
          const bgRegex = new RegExp(bgPattern, 'i');
          document.addEventListener('click', function(e) {
            if (!e.isTrusted) return;
            const a = e.target.closest('a[href]');
            if (!a) return;
            if (!bgRegex.test(a.href)) return;
            e.preventDefault();
            e.stopPropagation();
            window.__gtinMarkBackgroundLink(a.href);
            window.webkit.messageHandlers.openBackground.postMessage(a.href);
          }, true);
        })();
        """
    }

    /// Автовыбор «По объемно-сортовому учету» и кнопка «Далее» на экране
    /// выбора способа наполнения документа.
    private func enrichmentPickerScript() -> String {
        return """
        (function() {
          if (window.__gtinEnrichmentPickerActive) return;
          window.__gtinEnrichmentPickerActive = true;
          let busy = false;
          setInterval(function() {
            const pickers = document.querySelectorAll('[data-test-id^="enrichmentSourcePicker_"]');
            if (!pickers.length) { busy = false; return; }
            if (busy) return;
            let card = null;
            pickers.forEach(function(el) {
              if (!card && /объемно-сортов/i.test(el.textContent)) card = el;
            });
            if (!card) return;
            busy = true;
            card.click();
            setTimeout(function() {
              const next = Array.from(document.querySelectorAll('button'))
                .find(function(b) { return /^\\s*Далее\\s*$/i.test(b.textContent); });
              if (next) next.click();
            }, 400);
          }, 700);
        })();
        """
    }

    private func injectHelperScripts(in webView: WKWebView) {
        webView.evaluateJavaScript(bridgeShim())
        injectBundleScript("page", in: webView)
        injectBundleScript("android_page_bridge", in: webView)
        webView.evaluateJavaScript(contextMenuScript())
        webView.evaluateJavaScript(enrichmentPickerScript())
        let viewportJS = """
        (function() {
          var meta = document.querySelector('meta[name="viewport"]');
          if (!meta) { meta = document.createElement('meta'); meta.name = 'viewport'; document.head.appendChild(meta); }
          meta.content = 'width=1280, minimum-scale=0.25, maximum-scale=3.0, user-scalable=yes';
          window.scrollTo(0, 0);
        })();
        """
        webView.evaluateJavaScript(viewportJS)
        webView.evaluateJavaScript(
            "if (window.__gtinApplyBackgroundMarks) window.__gtinApplyBackgroundMarks();")
        // Повторная жёлтая подсветка номеров заказов: список переживает перезагрузку.
        if let raw = defaults.string(forKey: MainViewController.orderNumbersKey), !raw.isEmpty {
            webView.evaluateJavaScript(
                "if (window.__gtinOrdersMarks) window.__gtinOrdersMarks.setNumbersFromText(\(quoteJS(raw)));")
        }
    }

    private func injectBundleScript(_ name: String, in webView: WKWebView) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "js"),
              let script = try? String(contentsOf: url, encoding: .utf8) else {
            toast("Не найден \(name).js в бандле")
            return
        }
        webView.evaluateJavaScript(script)
    }

    // MARK: - Импорт базы

    private func promptImportBase() {
        let alert = UIAlertController(title: "Импорт базы", message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: "Из файла (проводник)", style: .default) { [weak self] _ in
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.json, UTType.text, UTType.data])
            picker.delegate = self
            self?.present(picker, animated: true)
        })
        alert.addAction(UIAlertAction(title: "По ссылке Google Docs", style: .default) { [weak self] _ in
            self?.promptImportURL()
        })
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        present(alert, animated: true)
    }

    private func promptImportURL() {
        let alert = UIAlertController(title: "Импорт базы по ссылке",
                                      message: "Вставьте открытую ссылку на документ Google Docs.",
                                      preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "https://docs.google.com/document/d/…" }
        alert.addAction(UIAlertAction(title: "Импортировать", style: .default) { [weak self] _ in
            guard let url = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespaces),
                  !url.isEmpty else { return }
            self?.downloadAndImport(url)
        })
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        present(alert, animated: true)
    }

    private func downloadAndImport(_ rawURL: String) {
        let urlString = convertGoogleDocsURL(rawURL)
        toast("Загружаю базу по ссылке…")
        guard let url = URL(string: urlString) else { toast("Некорректная ссылка"); return }
        URLSession.shared.dataTask(with: url) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let error = error { self.toast("Ошибка загрузки: \(error.localizedDescription)"); return }
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<400).contains(code), let data = data,
                      let text = String(data: data, encoding: .utf8) else {
                    self.toast("Ошибка загрузки: HTTP \(code)")
                    return
                }
                do {
                    let base = try self.parseImportedBaseText(text)
                    try self.applyImportedBase(base)
                } catch {
                    self.toast("Ошибка импорта: \(error.localizedDescription)")
                }
            }
        }.resume()
    }

    private func convertGoogleDocsURL(_ url: String) -> String {
        if let range = url.range(of: "docs\\.google\\.com/document/d/([a-zA-Z0-9_-]+)",
                                 options: .regularExpression) {
            let id = String(url[range]).components(separatedBy: "/d/").last ?? ""
            if id != "e" && !id.isEmpty {
                return "https://docs.google.com/document/d/\(id)/export?format=txt"
            }
        }
        if url.contains("docs.google.com/spreadsheets/d/") && !url.contains("/export?"),
           let range = url.range(of: "spreadsheets/d/([a-zA-Z0-9_-]+)", options: .regularExpression) {
            let id = String(url[range]).components(separatedBy: "/d/").last ?? ""
            return "https://docs.google.com/spreadsheets/d/\(id)/export?format=csv"
        }
        return url
    }

    private func parseImportedBaseText(_ text: String) throws -> [String: [String: Any]] {
        if let brace = text.firstIndex(of: "{") {
            let json = String(text[brace...])
            if let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] {
                if let base = obj["base"] as? [String: [String: Any]] { return base }
                if obj["library"] != nil, let base = importBaseFromSettings(obj), !base.isEmpty { return base }
                if let base = obj as? [String: [String: Any]] { return base }
            }
        }
        return parseCSVBase(text)
    }

    private func parseCSVBase(_ text: String) -> [String: [String: Any]] {
        var base: [String: [String: Any]] = [:]
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts: [String]
            if trimmed.contains(";") { parts = trimmed.components(separatedBy: ";") }
            else if trimmed.contains("\t") { parts = trimmed.components(separatedBy: "\t") }
            else if trimmed.contains(",") { parts = trimmed.components(separatedBy: ",") }
            else { continue }
            guard parts.count >= 2 else { continue }
            let name = parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            let gtin = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            var multiplier = 1
            if parts.count > 2, let m = Int(parts[2].trimmingCharacters(in: CharacterSet(charactersIn: "\" "))) {
                multiplier = m
            }
            let key = MainViewController.normalizeName(name)
            guard !key.isEmpty, !gtin.isEmpty else { continue }
            base[key] = ["gtin": gtin, "multiplier": multiplier]
        }
        return base
    }

    private func applyImportedBase(_ base: [String: [String: Any]]) throws {
        guard !base.isEmpty else { toast("В файле не найдено записей базы"); return }
        for (key, item) in base {
            guard let gtin = item["gtin"] as? String, !gtin.isEmpty else {
                throw NSError(domain: "GTINHelper", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Некорректная запись: \(key)"])
            }
        }
        let data = try JSONSerialization.data(withJSONObject: base)
        defaults.set(String(data: data, encoding: .utf8), forKey: MainViewController.baseKey)
        // Обновляем мост во всех открытых вкладках.
        for tab in tabs { tab.evaluateJavaScript(bridgeShim()) }
        toast("Импортировано записей: \(base.count)")
    }

    // MARK: - Экспорт базы

    private func shareBase() {
        let base = defaults.string(forKey: MainViewController.baseKey) ?? "{}"
        let settings = defaults.string(forKey: MainViewController.settingsKey) ?? "{}"
        var payload: [String: Any] = ["library": ["tables": []]]
        if let s = try? JSONSerialization.jsonObject(with: Data(settings.utf8)) { payload["settings"] = s }
        if let b = try? JSONSerialization.jsonObject(with: Data(base.utf8)) { payload["base"] = b }
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
        let text = "GTIN Helper\nБаза данных:\n" + (String(data: data, encoding: .utf8) ?? "{}")
        let activity = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        present(activity, animated: true)
    }

    private func openSettings() {
        navigationController?.pushViewController(SettingsViewController(), animated: true)
    }

    private func clearHelperMarks() {
        defaults.removeObject(forKey: MainViewController.orderNumbersKey)
        for tab in tabs {
            tab.evaluateJavaScript(
                "if (window.__gtinOrdersMarks) window.__gtinOrdersMarks.clearNumbers();" +
                "if (window.__gtinClearBackgroundMarks) window.__gtinClearBackgroundMarks();")
        }
        toast("Пометки помощника очищены")
    }

    // MARK: - База и настройки

    private func ensureBaseLoaded() {
        guard defaults.string(forKey: MainViewController.baseKey) == nil else { return }
        if let url = Bundle.main.url(forResource: "gtin-settings-2026-12-04", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let base = importBaseFromSettings(obj), !base.isEmpty,
           let json = try? JSONSerialization.data(withJSONObject: base) {
            defaults.set(String(data: json, encoding: .utf8), forKey: MainViewController.baseKey)
            return
        }
        let demo: [String: [String: Any]] = [
            "nice парфюм для дома black pepper 0.3л": ["gtin": "04620219555861", "multiplier": 1],
            "septivit special гель для стирки santal sage 1л": ["gtin": "04620219551023", "multiplier": 1]
        ]
        if let json = try? JSONSerialization.data(withJSONObject: demo) {
            defaults.set(String(data: json, encoding: .utf8), forKey: MainViewController.baseKey)
        }
    }

    private func ensureDefaultSettings() {
        guard defaults.string(forKey: MainViewController.settingsKey) == nil else { return }
        let settings: [String: Any] = [
            "startUrl": MainViewController.defaultStartURL,
            "rowSelector": "button[data-test-id^=\"documentPosition_\"]",
            "nameSelector": "[data-test-id=\"productName\"]",
            "qtySelector": "[data-test-id=\"quantityGoods\"]",
            "gtinInputSelector": "input[inputmode=\"numeric\"][type=\"text\"]",
            "qtyInputSelector": "input[inputmode=\"decimal\"][type=\"text\"][placeholder=\"0\"]",
            "saveButtonSelector": "button",
            "saveButtonText": "сохранить|сохр|save",
            "editButtonSelector": "button[data-test-id^=\"documentPosition_\"]",
            "delayMs": 800,
            "backgroundLinkPattern": "/shipment/enrichment/"
        ]
        if let data = try? JSONSerialization.data(withJSONObject: settings) {
            defaults.set(String(data: data, encoding: .utf8), forKey: MainViewController.settingsKey)
        }
    }

    private func currentSettings() -> [String: Any] {
        guard let raw = defaults.string(forKey: MainViewController.settingsKey),
              let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any]
        else { return [:] }
        return obj
    }

    private func importBaseFromSettings(_ obj: [String: Any]) -> [String: [String: Any]]? {
        guard let library = obj["library"] as? [String: Any],
              let tables = library["tables"] as? [[String: Any]] else { return nil }
        var base: [String: [String: Any]] = [:]
        for table in tables {
            if let enabled = table["enabled"] as? Bool, !enabled { continue }
            guard let products = table["products"] as? [[Any]] else { continue }
            for product in products {
                guard product.count >= 2, let name = product[0] as? String else { continue }
                var gtin = ""
                if let arr = product[1] as? [String], let first = arr.first { gtin = first }
                else if let s = product[1] as? String { gtin = s }
                let multiplier = (product.count > 2 ? product[2] as? Int : nil) ?? 1
                let key = MainViewController.normalizeName(name)
                guard !key.isEmpty, !gtin.isEmpty else { continue }
                base[key] = ["gtin": gtin, "multiplier": multiplier]
            }
        }
        return base
    }

    static func normalizeName(_ name: String) -> String {
        var result = name.lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .replacingOccurrences(of: ",", with: ".")
        result = result.replacingOccurrences(of: "[^a-z0-9а-я\\s\\-.]", with: " ",
                                             options: .regularExpression)
        result = result.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Утилиты

    private func toast(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        present(alert, animated: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            alert.dismiss(animated: true)
        }
    }
}

// MARK: - WKNavigationDelegate / WKUIDelegate / WKScriptMessageHandler

extension MainViewController: WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        injectHelperScripts(in: webView)
        // Даём странице отрисоваться с новым viewport, затем подгоняем масштаб
        // под ширину экрана (iPhone XR и другие).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.applyInitialScale(to: webView)
        }
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        completionHandler(false)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        completionHandler(nil)
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        switch message.name {
        case "toast":
            toast(String(describing: message.body))
        case "saveBase":
            if let json = message.body as? String,
               (try? JSONSerialization.jsonObject(with: Data(json.utf8))) != nil {
                defaults.set(json, forKey: MainViewController.baseKey)
            }
        case "linkLongPress":
            guard let href = message.body as? String else { return }
            showLinkMenu(href, in: message.webView)
        case "openBackground":
            guard let href = message.body as? String else { return }
            addTab(url: href, switchTo: false)
            toast("Открыто в фоновой вкладке")
        default:
            break
        }
    }

    private func showLinkMenu(_ href: String, in webView: WKWebView?) {
        let alert = UIAlertController(title: href, message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: "Открыть здесь", style: .default) { _ in
            if let url = URL(string: href) { webView?.load(URLRequest(url: url)) }
        })
        alert.addAction(UIAlertAction(title: "Открыть в фоновой вкладке", style: .default) { [weak self] _ in
            webView?.evaluateJavaScript(
                "if (window.__gtinMarkBackgroundLink) window.__gtinMarkBackgroundLink(\(self?.quoteJS(href) ?? "\"\""));")
            self?.addTab(url: href, switchTo: false)
            self?.toast("Открыто в фоновой вкладке")
        })
        alert.addAction(UIAlertAction(title: "Скопировать ссылку", style: .default) { _ in
            UIPasteboard.general.string = href
        })
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        present(alert, animated: true)
    }
}

// MARK: - UIDocumentPickerDelegate

extension MainViewController: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let base = try parseImportedBaseText(text)
            try applyImportedBase(base)
        } catch {
            toast("Ошибка импорта: \(error.localizedDescription)")
        }
    }
}
