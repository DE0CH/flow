import UIKit

// Native iOS .insetGrouped overview of all Highlights & Notes across the user's library.

final class NotesOverviewController: UITableViewController {
    var onOpenHighlight: ((BookRecord, String) -> Void)?
    var onOpenSettings: (() -> Void)?

    private struct Group {
        let book: BookRecord
        let annotations: [Annotation]
    }
    private var groups: [Group] = []

    init() {
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Notes"
        navigationItem.largeTitleDisplayMode = .always
        tableView.register(HighlightTableCell.self, forCellReuseIdentifier: HighlightTableCell.reuseID)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 76

        let shareItem = UIBarButtonItem(
            image: UIImage(systemName: "square.and.arrow.up"),
            style: .plain,
            target: self,
            action: #selector(exportAllMarkdown)
        )
        shareItem.accessibilityLabel = "Export Markdown"
        let settingsItem = UIBarButtonItem(
            image: UIImage(systemName: "gearshape"),
            style: .plain,
            target: self,
            action: #selector(settingsTapped)
        )
        settingsItem.accessibilityLabel = "Settings"
        navigationItem.rightBarButtonItems = [settingsItem, shareItem]

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadData),
            name: .flowModelDidChange,
            object: nil
        )
        reloadData()
    }

    @objc private func settingsTapped() {
        Haptics.light()
        onOpenSettings?()
    }

    @objc private func reloadData() {
        groups = AppModel.shared.books
            .filter { !$0.annotations.isEmpty }
            .sorted { ($0.updatedAt ?? $0.createdAt) > ($1.updatedAt ?? $1.createdAt) }
            .map { book in
                let sorted = book.annotations.sorted { $0.updatedAt > $1.updatedAt }
                return Group(book: book, annotations: sorted)
            }

        if groups.isEmpty {
            var cfg = UIContentUnavailableConfiguration.empty()
            cfg.image = UIImage(systemName: "highlighter")
            cfg.text = "No Highlights Yet"
            cfg.secondaryText = "Select text while reading any book to save highlights and notes."
            contentUnavailableConfiguration = cfg
        } else {
            contentUnavailableConfiguration = nil
        }
        tableView.reloadData()
    }

    @objc private func exportAllMarkdown() {
        Haptics.light()
        let md = groups.map { AppModel.shared.markdownExport(for: $0.book) }.joined(separator: "\n---\n\n")
        guard !md.isEmpty else { return }
        let sheet = UIActivityViewController(activityItems: [md], applicationActivities: nil)
        if let pop = sheet.popoverPresentationController {
            pop.barButtonItem = navigationItem.rightBarButtonItems?.last
        }
        present(sheet, animated: true)
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        groups.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        groups[section].book.displayTitle
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        groups[section].annotations.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: HighlightTableCell.reuseID, for: indexPath) as! HighlightTableCell
        let ann = groups[indexPath.section].annotations[indexPath.row]
        cell.configure(annotation: ann)
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        Haptics.light()
        let group = groups[indexPath.section]
        let ann = group.annotations[indexPath.row]
        onOpenHighlight?(group.book, ann.cfi)
    }

    override func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        let group = groups[indexPath.section]
        let ann = group.annotations[indexPath.row]
        let del = UIContextualAction(style: .destructive, title: "Delete") { _, _, done in
            Haptics.medium()
            AppModel.shared.removeAnnotation(bookId: group.book.id, cfi: ann.cfi)
            done(true)
        }
        del.image = UIImage(systemName: "trash")
        return UISwipeActionsConfiguration(actions: [del])
    }
}

/// Reusable highlight row with colored indicator bar, quote text, optional note, and chapter caption.
final class HighlightTableCell: UITableViewCell {
    static let reuseID = "HighlightTableCell"

    private let colorBar = UIView()
    private let quoteLabel = UILabel()
    private let noteLabel = UILabel()
    private let metaLabel = UILabel()
    private let textStack = UIStackView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        colorBar.translatesAutoresizingMaskIntoConstraints = false
        colorBar.layer.cornerRadius = 2
        contentView.addSubview(colorBar)

        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 4

        quoteLabel.font = .systemFont(ofSize: 15, weight: .regular)
        quoteLabel.textColor = .label
        quoteLabel.numberOfLines = 4

        noteLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        noteLabel.textColor = .secondaryLabel
        noteLabel.numberOfLines = 3

        metaLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        metaLabel.textColor = .tertiaryLabel

        textStack.addArrangedSubview(quoteLabel)
        textStack.addArrangedSubview(noteLabel)
        textStack.addArrangedSubview(metaLabel)
        contentView.addSubview(textStack)

        NSLayoutConstraint.activate([
            colorBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            colorBar.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            colorBar.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            colorBar.widthAnchor.constraint(equalToConstant: 4),

            textStack.leadingAnchor.constraint(equalTo: colorBar.trailingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            textStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 11),
            textStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -11),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(annotation: Annotation) {
        colorBar.backgroundColor = annotation.color.uiColor
        quoteLabel.text = annotation.text
        if let notes = annotation.notes, !notes.isEmpty {
            noteLabel.text = notes
            noteLabel.isHidden = false
        } else {
            noteLabel.isHidden = true
        }
        metaLabel.text = annotation.spine.title
        metaLabel.isHidden = annotation.spine.title.isEmpty
    }
}
