import UIKit

/// Дев. настройки: редактирование JSON с селекторами и параметрами заполнения.
class SettingsViewController: UIViewController {

    private var textView: UITextView!

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Дев. настройки"
        view.backgroundColor = .systemBackground

        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(title: "Сохранить", style: .done, target: self, action: #selector(save)),
            UIBarButtonItem(title: "Сбросить", style: .plain, target: self, action: #selector(resetDefaults))
        ]

        let hint = UILabel()
        hint.text = "CSS-селекторы и параметры заполнения. Если вёрстка сайта изменилась — отредактируйте здесь."
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabel
        hint.numberOfLines = 0
        hint.translatesAutoresizingMaskIntoConstraints = false

        textView = UITextView()
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.layer.borderColor = UIColor.separator.cgColor
        textView.layer.borderWidth = 1
        textView.layer.cornerRadius = 8
        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.text = UserDefaults.standard.string(forKey: MainViewController.settingsKey) ?? "{}"
        prettyPrint()

        view.addSubview(hint)
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            hint.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            hint.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            hint.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            textView.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 8),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            textView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12)
        ])
    }

    private func prettyPrint() {
        guard let data = textView.text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: pretty, encoding: .utf8) else { return }
        textView.text = str
    }

    @objc private func save() {
        guard let data = textView.text.data(using: .utf8),
              (try? JSONSerialization.jsonObject(with: data)) != nil else {
            let alert = UIAlertController(title: "Ошибка", message: "Некорректный JSON", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
            return
        }
        UserDefaults.standard.set(textView.text, forKey: MainViewController.settingsKey)
        navigationController?.popViewController(animated: true)
    }

    @objc private func resetDefaults() {
        UserDefaults.standard.removeObject(forKey: MainViewController.settingsKey)
        let alert = UIAlertController(title: nil, message: "Настройки будут сброшены при следующем запуске приложения", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            self.navigationController?.popViewController(animated: true)
        })
        present(alert, animated: true)
    }
}
