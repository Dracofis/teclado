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
    private let checker = UITextChecker()
    private let ptLang = UITextChecker.availableLanguages.first { $0.hasPrefix("pt") } ?? "pt_BR"
    private let suggestionBar = UIStackView()
    private var suggestionWork: DispatchWorkItem?
    private var lastFix: (original: String, fixed: String)?
    private var letterKeys: [UIButton] = []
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

        suggestionBar.distribution = .fillEqually
        suggestionBar.heightAnchor.constraint(equalToConstant: 34).isActive = true

        let main = UIStackView(arrangedSubviews: [bar, suggestionBar, rows])
        main.axis = .vertical
        main.spacing = 6
        main.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(main)

        let height = view.heightAnchor.constraint(equalToConstant: 340)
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
        letterKeys = []
        let accents = "á à â ã é ê í ó ô õ ú"
        let layout = numbers
            ? ["1 2 3 4 5 6 7 8 9 0", "- / : ; ( ) $ & @ \"", ". , ? ! ' % + = _ #"]
            : [accents, "q w e r t y u i o p", "a s d f g h j k l ç", "z x c v b n m"]

        for (index, line) in layout.enumerated() {
            var keys = line.split(separator: " ").map { char -> UIButton in
                let base = String(char)
                let button = key(shift ? base.uppercased() : base) { [weak self] in
                    guard let self else { return }
                    self.type(self.shift ? base.uppercased() : base)
                    if self.shift { self.shift = false; self.updateShift() }
                }
                button.accessibilityIdentifier = base
                letterKeys.append(button)
                return button
            }
            if index == layout.count - 1 {
                if !numbers {
                    keys.insert(key(shift ? "⬆︎" : "⇧") { [weak self] in
                        self?.shift.toggle(); self?.updateShift()
                    }, at: 0)
                }
                keys.append(key("⌫") { [weak self] in
                    self?.erase()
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
        let button = UIButton(type: .custom)
        button.configurationUpdateHandler = { $0.alpha = $0.isHighlighted ? 0.4 : 1 }
        button.setTitle(title, for: .normal)
        button.setTitleColor(.label, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 20)
        button.backgroundColor = .secondarySystemBackground
        button.layer.cornerRadius = 6
        button.addAction(UIAction { _ in action() }, for: .touchDown)
        return button
    }

    private func updateShift() {
        for button in letterKeys {
            guard let base = button.accessibilityIdentifier else { continue }
            button.setTitle(shift ? base.uppercased() : base, for: .normal)
        }
    }

    private func type(_ text: String) {
        lastFix = nil
        if [" ", ".", ",", "?", "!", "\n"].contains(text) { autocorrect(then: text) }
        textDocumentProxy.insertText(text)
        schedule()
        scheduleSuggestions()
    }

    // Apagar logo após uma correção devolve a palavra original
    private func erase() {
        if let fix = lastFix,
           textDocumentProxy.documentContextBeforeInput?.hasSuffix(fix.fixed + " ") == true {
            replace(count: fix.fixed.count + 1, with: fix.original + " ")
        } else {
            textDocumentProxy.deleteBackward()
        }
        lastFix = nil
        schedule()
        scheduleSuggestions()
    }

    // MARK: Corretor

    private func currentWord() -> String {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        return String(before.reversed().prefix { $0.isLetter }.reversed())
    }

    private func replace(count: Int, with text: String) {
        for _ in 0..<count { textDocumentProxy.deleteBackward() }
        textDocumentProxy.insertText(text)
    }

    private func corrections(for word: String) -> [String] {
        let range = NSRange(location: 0, length: word.utf16.count)
        let wrong = checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0,
                                                  wrap: false, language: ptLang)
        if wrong.location == NSNotFound { return [] }
        return checker.guesses(forWordRange: range, in: word, language: ptLang) ?? []
    }

    private func autocorrect(then separator: String) {
        let word = currentWord()
        // palavras curtas e nomes com maiúscula ficam como estão
        guard word.count >= 3, word.first?.isLowercase == true,
              let fixed = corrections(for: word).first else { return }
        replace(count: word.count, with: fixed)
        if separator == " " { lastFix = (word, fixed) }
    }

    private func scheduleSuggestions() {
        suggestionWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.showSuggestions() }
        suggestionWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func showSuggestions() {
        suggestionBar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let word = currentWord()
        if word.isEmpty { return }
        let range = NSRange(location: 0, length: word.utf16.count)
        var list = corrections(for: word)
        list += checker.completions(forPartialWordRange: range, in: word, language: ptLang) ?? []
        for option in list.prefix(3) {
            suggestionBar.addArrangedSubview(key(option) { [weak self] in
                guard let self else { return }
                self.replace(count: self.currentWord().count, with: option + " ")
                self.lastFix = nil
                self.schedule()
                self.scheduleSuggestions()
            })
        }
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
