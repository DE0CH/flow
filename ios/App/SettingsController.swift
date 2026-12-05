import UIKit
import UniformTypeIdentifiers

// Native iOS 26 .insetGrouped Settings controller with real UISwitch, menus,
// offline storage management, custom fonts, and Flow .zip backup/restore.

final class SettingsController: UITableViewController, UIDocumentPickerDelegate {
    var onSignedOut: (() -> Void)?

    private enum Section: Int, CaseIterable {
        case account
        case offline
        case reading
        case backup
    }

    init() {
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Settings"
        navigationItem.largeTitleDisplayMode = .always

        let doneItem = UIBarButtonItem(
            systemItem: .close,
            primaryAction: UIAction { [weak self] _ in
                Haptics.light()
                self?.dismiss(animated: true)
            }
        )
        doneItem.accessibilityIdentifier = "settings-close-btn"
        navigationItem.rightBarButtonItem = doneItem

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(modelDidChange),
            name: .flowModelDidChange,
            object: nil
        )
    }

    @objc private func modelDidChange() {
        tableView.reloadData()
    }

    // MARK: - Table Data Source

    override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section)! {
        case .account: return "Account"
        case .offline: return "Offline Storage"
        case .reading: return "Reading"
        case .backup:  return "Import & Backup"
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .account: return 3
        case .offline: return 3
        case .reading: return 3
        case .backup:  return 3
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let model = AppModel.shared
        let sec = Section(rawValue: indexPath.section)!

        switch (sec, indexPath.row) {
        case (.account, 0):
            let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
            cell.selectionStyle = .none
            var cfg = cell.defaultContentConfiguration()
            cfg.text = model.accountEmail.isEmpty ? "Signed in" : model.accountEmail
            cfg.textProperties.font = .systemFont(ofSize: 16, weight: .semibold)
            let status = model.isOnline ? "Synced \(model.syncTimeLabel()) · Firebase Flow" : "Offline · Last synced \(model.syncTimeLabel())"
            cfg.secondaryText = status
            cfg.secondaryTextProperties.color = .secondaryLabel
            cfg.image = UIImage(systemName: "person.crop.circle.fill")
            cfg.imageProperties.tintColor = .systemBlue
            cfg.imageProperties.maximumSize = CGSize(width: 34, height: 34)
            cell.contentConfiguration = cfg
            return cell

        case (.account, 1):
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            var cfg = cell.defaultContentConfiguration()
            cfg.text = model.isSyncing ? "Syncing…" : "Sync Now"
            cfg.textProperties.color = .systemBlue
            cell.contentConfiguration = cfg
            if model.isSyncing {
                let sp = UIActivityIndicatorView(style: .medium)
                sp.startAnimating()
                cell.accessoryView = sp
            }
            return cell

        case (.account, 2):
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            var cfg = cell.defaultContentConfiguration()
            cfg.text = "Sign Out"
            cfg.textProperties.color = .systemRed
            cell.contentConfiguration = cfg
            return cell

        case (.offline, 0):
            let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
            cell.selectionStyle = .none
            var cfg = cell.defaultContentConfiguration()
            cfg.text = "Downloaded Books"
            cfg.secondaryText = model.cachedStorageLabel()
            cell.contentConfiguration = cfg
            return cell

        case (.offline, 1):
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            var cfg = cell.defaultContentConfiguration()
            let missing = model.uncachedBookCount
            cfg.text = missing > 0 ? "Download All Books (\(missing))" : "All Books Downloaded"
            cfg.textProperties.color = missing > 0 ? .systemBlue : .secondaryLabel
            cell.contentConfiguration = cfg
            cell.selectionStyle = missing > 0 ? .default : .none
            return cell

        case (.offline, 2):
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            var cfg = cell.defaultContentConfiguration()
            cfg.text = "Clear Offline Files"
            cfg.textProperties.color = .label
            cell.contentConfiguration = cfg
            return cell

        case (.reading, 0):
            let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
            var cfg = cell.defaultContentConfiguration()
            cfg.text = "Appearance"
            switch model.settings.colorScheme {
            case .system: cfg.secondaryText = "System"
            case .light:  cfg.secondaryText = "Light"
            case .dark:   cfg.secondaryText = "Dark"
            }
            cell.contentConfiguration = cfg
            cell.accessoryType = .disclosureIndicator
            return cell

        case (.reading, 1):
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            cell.selectionStyle = .none
            var cfg = cell.defaultContentConfiguration()
            cfg.text = "Auto Selection Menu"
            cell.contentConfiguration = cfg
            let toggle = UISwitch()
            toggle.isOn = model.settings.enableTextSelectionMenu
            toggle.accessibilityIdentifier = "settings-selection-switch"
            toggle.addAction(UIAction { _ in
                Haptics.selection()
                AppModel.shared.updateGlobalSettings { s in
                    s.enableTextSelectionMenu = toggle.isOn
                }
            }, for: .valueChanged)
            cell.accessoryView = toggle
            return cell

        case (.reading, 2):
            let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
            var cfg = cell.defaultContentConfiguration()
            cfg.text = "Custom Fonts"
            let count = model.store.listCustomFonts().count
            cfg.secondaryText = count == 0 ? "None" : "\(count) installed"
            cell.contentConfiguration = cfg
            cell.accessoryType = .disclosureIndicator
            return cell

        case (.backup, 0):
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            var cfg = cell.defaultContentConfiguration()
            cfg.text = "Import ePub from URL…"
            cfg.textProperties.color = .systemBlue
            cell.contentConfiguration = cfg
            return cell

        case (.backup, 1):
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            var cfg = cell.defaultContentConfiguration()
            cfg.text = "Export Flow Backup (.zip)"
            cell.contentConfiguration = cfg
            return cell

        default:
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            var cfg = cell.defaultContentConfiguration()
            cfg.text = "Restore Flow Backup (.zip)…"
            cell.contentConfiguration = cfg
            return cell
        }
    }

    // MARK: - Selection

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let sec = Section(rawValue: indexPath.section)!

        switch (sec, indexPath.row) {
        case (.account, 1):
            Haptics.light()
            Task { @MainActor in
                await AppModel.shared.syncNow()
                Haptics.success()
            }

        case (.account, 2):
            Haptics.warning()
            let alert = UIAlertController(
                title: "Sign Out?",
                message: "Your local offline books remain cached until cleared.",
                preferredStyle: .actionSheet
            )
            alert.addAction(UIAlertAction(title: "Sign Out", style: .destructive) { [weak self] _ in
                AppModel.shared.signOut()
                self?.dismiss(animated: true) {
                    self?.onSignedOut?()
                }
            })
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            presentActionSheet(alert, indexPath: indexPath)

        case (.offline, 1):
            guard AppModel.shared.uncachedBookCount > 0 else { return }
            Haptics.light()
            Task { @MainActor in
                await AppModel.shared.downloadAllMissing()
                Haptics.success()
            }

        case (.offline, 2):
            Haptics.warning()
            let alert = UIAlertController(
                title: "Clear Offline Files?",
                message: "Cached .epub files will be removed from this iPhone. Your synced library, highlights, and progress stay safe in Firebase.",
                preferredStyle: .actionSheet
            )
            alert.addAction(UIAlertAction(title: "Clear Offline Files", style: .destructive) { _ in
                AppModel.shared.clearOfflineCache()
                Haptics.success()
            })
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            presentActionSheet(alert, indexPath: indexPath)

        case (.reading, 0):
            Haptics.light()
            let sheet = UIAlertController(title: "Appearance", message: nil, preferredStyle: .actionSheet)
            for (title, pref): (String, ColorSchemePreference) in [("System", .system), ("Light", .light), ("Dark", .dark)] {
                let label = (AppModel.shared.settings.colorScheme == pref) ? "\(title) ✓" : title
                sheet.addAction(UIAlertAction(title: label, style: .default) { _ in
                    Haptics.selection()
                    AppModel.shared.updateGlobalSettings { $0.colorScheme = pref }
                })
            }
            sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            presentActionSheet(sheet, indexPath: indexPath)

        case (.reading, 2):
            Haptics.light()
            let vc = CustomFontsController()
            navigationController?.pushViewController(vc, animated: true)

        case (.backup, 0):
            Haptics.light()
            presentURLImportPrompt()

        case (.backup, 1):
            Haptics.light()
            do {
                let url = try AppModel.shared.exportBackupFile()
                let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                if let pop = share.popoverPresentationController, let cell = tableView.cellForRow(at: indexPath) {
                    pop.sourceView = cell
                    pop.sourceRect = cell.bounds
                }
                present(share, animated: true)
            } catch {
                showAlert(title: "Export Failed", message: error.localizedDescription)
            }

        case (.backup, 2):
            Haptics.light()
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.zip], asCopy: true)
            picker.delegate = self
            present(picker, animated: true)

        default:
            break
        }
    }

    private func presentActionSheet(_ alert: UIAlertController, indexPath: IndexPath) {
        if let pop = alert.popoverPresentationController, let cell = tableView.cellForRow(at: indexPath) {
            pop.sourceView = cell
            pop.sourceRect = cell.bounds
        }
        present(alert, animated: true)
    }

    private func presentURLImportPrompt() {
        let alert = UIAlertController(
            title: "Import ePub from URL",
            message: "Enter a direct .epub download URL.",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = "https://example.com/book.epub"
            tf.keyboardType = .URL
            tf.autocapitalizationType = .none
        }
        alert.addAction(UIAlertAction(title: "Import", style: .default) { [weak self] _ in
            guard let text = alert.textFields?.first?.text, !text.isEmpty else { return }
            Task { @MainActor in
                do {
                    try await AppModel.shared.importFromURL(text)
                    Haptics.success()
                } catch {
                    self?.showAlert(title: "Import Failed", message: error.localizedDescription)
                }
            }
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alert, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        Task { @MainActor in
            do {
                try await AppModel.shared.importLocalFile(at: url)
                Haptics.success()
            } catch {
                showAlert(title: "Restore Failed", message: error.localizedDescription)
            }
        }
    }

    private func showAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

/// Manages user-imported .ttf / .otf / .woff2 reading fonts.
final class CustomFontsController: UITableViewController, UIDocumentPickerDelegate {
    private var fonts: [URL] = []

    init() {
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Custom Fonts"
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "plus"),
            style: .plain,
            target: self,
            action: #selector(importFont)
        )
        reloadFonts()
    }

    private func reloadFonts() {
        fonts = AppModel.shared.store.listCustomFonts()
        if fonts.isEmpty {
            var cfg = UIContentUnavailableConfiguration.empty()
            cfg.image = UIImage(systemName: "textformat")
            cfg.text = "No Custom Fonts"
            cfg.secondaryText = "Tap + to import .ttf, .otf, or .woff2 fonts for reading."
            contentUnavailableConfiguration = cfg
        } else {
            contentUnavailableConfiguration = nil
        }
        tableView.reloadData()
    }

    @objc private func importFont() {
        Haptics.light()
        let ttf = UTType(filenameExtension: "ttf") ?? .font
        let otf = UTType(filenameExtension: "otf") ?? .font
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [ttf, otf, .font], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = true
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Task { @MainActor in
            for url in urls {
                try? await AppModel.shared.importLocalFile(at: url)
            }
            Haptics.success()
            reloadFonts()
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        fonts.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        let url = fonts[indexPath.row]
        var cfg = cell.defaultContentConfiguration()
        cfg.text = url.deletingPathExtension().lastPathComponent
        cfg.secondaryText = url.lastPathComponent
        cfg.secondaryTextProperties.color = .secondaryLabel
        cell.contentConfiguration = cfg
        return cell
    }

    override func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        let url = fonts[indexPath.row]
        let del = UIContextualAction(style: .destructive, title: "Delete") { [weak self] _, _, done in
            Haptics.medium()
            AppModel.shared.store.removeCustomFont(filename: url.lastPathComponent)
            AppModel.shared.notify()
            self?.reloadFonts()
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [del])
    }
}
