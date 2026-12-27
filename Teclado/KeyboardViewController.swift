import UIKit

final class KeyboardViewController: UIInputViewController {

    private let langs = [("en", "EN"), ("es", "ES"), ("fr", "FR")]
    private var lang = 0
    private var shift = false
    private var numbers = false

    private let translationButton = UIButton(type: .system)
    private let langButton = UIButton(type: .system)
    private let rows = UIStackView()

    private var pending: DispatchWorkItem?
    private var source = ""       // texto que foi traduzido
    private var translated = ""

    override func viewDidLoad() {
        super.viewDidLoad()

        translationButton.titleLabel?.numberOfLines = 2
        translationButton.titleLabel?.font = .boldSystemFont(ofSize: 16)
        translationButton.addAction(UIAction { [weak self] _ in self?.useTranslation() }, for: .touchUpInside)

        langButton.setTitle(langs[lang].1, for: .normal)
        langButton.widthAnchor.constraint(equalToConstant: 48).isActive = true
        langButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.lang = (self.lang + 1) % self.langs.count
            self.langButton.setTitle(self.langs[self.lang].1, for: .normal)
            self.source = ""
            self.schedule()
        }, for: .touchUpInside)

        let bar = UIStackView(arrangedSubviews: [translationButton, langButton])
        bar.heightAnchor.constraint(equalToConstant: 46).isActive = true

        rows.axis = .vertical
        rows.spacing = 6
        rows.distribution = .fillEqually

        let main = UIStackView(arrangedSubviews: [bar, rows])
        main.axis = .vertical
        main.spacing = 6
        main.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(main)

        let height = view.heightAnchor.constraint(equalToConstant: 300)
        height.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            main.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            main.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4),
            main.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 3),
            main.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -3),
            height
        ])
        buildKeys()
        showMessage("Escreva em português…")
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        schedule()
    }

    // MARK: Teclas

    private func buildKeys() {
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let accents = "á à â ã é ê í ó ô õ ú"
        let layout = numbers
            ? ["1 2 3 4 5 6 7 8 9 0", "- / : ; ( ) $ & @ \"", ". , ? ! ' % + = _ #"]
            : [accents, "q w e r t y u i o p", "a s d f g h j k l ç", "z x c v b n m"]

        for (index, line) in layout.enumerated() {
            var keys = line.split(separator: " ").map { char -> UIButton in
                let c = shift ? String(char).uppercased() : String(char)
                return key(c) { [weak self] in
                    guard let self else { return }
                    self.type(c)
                    if self.shift { self.shift = false; self.buildKeys() }
                }
            }
            if index == layout.count - 1 {
                if !numbers {
                    keys.insert(key(shift ? "⬆︎" : "⇧") { [weak self] in
                        self?.shift.toggle(); self?.buildKeys()
                    }, at: 0)
                }
                keys.append(key("⌫") { [weak self] in
                    self?.textDocumentProxy.deleteBackward(); self?.schedule()
                })
            }
            addRow(keys)
        }

        let mode = key(numbers ? "ABC" : "123") { [weak self] in
            self?.numbers.toggle(); self?.buildKeys()
        }
        let globe = key("🌐") {}
        globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        let space = key("espaço") { [weak self] in self?.type(" ") }
        let enter = key("⏎") { [weak self] in self?.type("\n") }

        let bottom = UIStackView(arrangedSubviews: [mode, globe, space, enter])
        bottom.spacing = 5
        [mode, globe, enter].forEach { $0.widthAnchor.constraint(equalToConstant: 58).isActive = true }
        rows.addArrangedSubview(bottom)
    }

    private func addRow(_ keys: [UIButton]) {
        let row = UIStackView(arrangedSubviews: keys)
        row.spacing = 4
        row.distribution = .fillEqually
        rows.addArrangedSubview(row)
    }

    private func key(_ title: String, _ action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.setTitleColor(.label, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 20)
        button.backgroundColor = .secondarySystemBackground
        button.layer.cornerRadius = 6
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    private func type(_ text: String) {
        textDocumentProxy.insertText(text)
        schedule()
    }

    // MARK: Tradução

    private func currentText() -> String {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let line = before.components(separatedBy: "\n").last ?? ""
        return String(line.suffix(400))
    }

    private func showMessage(_ text: String) {
        translated = ""
        translationButton.setTitle(text, for: .normal)
    }

    private func schedule() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.translate() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func translate() {
        let text = currentText()
        if text.trimmingCharacters(in: .whitespaces).isEmpty {
            source = ""
            showMessage("Escreva em português…")
            return
        }
        guard hasFullAccess else {
            showMessage("Ative o Acesso Total nos Ajustes")
            return
        }
        if text == source && !translated.isEmpty { return }

        var url = URLComponents(string: "https://api.mymemory.translated.net/get")!
        url.queryItems = [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "langpair", value: "pt-BR|\(langs[lang].0)")
        ]
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let requestedLang = lang

        URLSession.shared.dataTask(with: url.url!) { [weak self] data, _, _ in
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            let result = (json?["responseData"] as? [String: Any])?["translatedText"] as? String
            DispatchQueue.main.async {
                guard let self, self.currentText() == text, self.lang == requestedLang else { return }
                guard let result else {
                    self.showMessage("Sem tradução. Verifique a internet.")
                    return
                }
                self.source = text
                self.translated = result
                self.translationButton.setTitle(result, for: .normal)
            }
        }.resume()
    }

    // Tocar na tradução troca o texto escrito por ela
    private func useTranslation() {
        guard !translated.isEmpty, currentText() == source else { return }
        for _ in 0..<source.count { textDocumentProxy.deleteBackward() }
        textDocumentProxy.insertText(translated)
        pending?.cancel()
        source = ""
        showMessage("Traduzido ✓")
    }
}
