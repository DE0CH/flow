import UIKit

// Native iOS 26 in-book search sheet with UISearchBar and chapter-grouped .insetGrouped results.

final class SearchSheetController: UIViewController,
                                   UISearchBarDelegate,
                                   UITableViewDataSource,
                                   UITableViewDelegate {
    var onSearch: ((String) -> Void)?
    var onSelectCfi: ((String) -> Void)?

    private let initialQuery: String
    private var groups: [SearchGroup] = []
    private var activeQuery: String = ""

    private let searchBar = UISearchBar()
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)

    init(initialQuery: String = "") {
        self.initialQuery = initialQuery
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        let hdr = UIStackView()
        hdr.translatesAutoresizingMaskIntoConstraints = false
        hdr.axis = .horizontal
        hdr.alignment = .center

        let titleLbl = UILabel()
        titleLbl.text = "Search in Book"
        titleLbl.font = .systemFont(ofSize: 20, weight: .bold)
        titleLbl.textColor = .label

        let closeBtn = Glass.circleIconButton(systemImage: "xmark", accessibilityLabel: "Close", pointSize: 13, weight: .bold)
        closeBtn.accessibilityIdentifier = "search-close-btn"
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.widthAnchor.constraint(equalToConstant: 34).isActive = true
        closeBtn.heightAnchor.constraint(equalToConstant: 34).isActive = true
        closeBtn.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)

        hdr.addArrangedSubview(titleLbl)
        hdr.addArrangedSubview(closeBtn)
        view.addSubview(hdr)

        searchBar.translatesAutoresizingMaskIntoConstraints = false
        searchBar.searchBarStyle = .minimal
        searchBar.placeholder = "Search text in this book"
        searchBar.delegate = self
        searchBar.text = initialQuery
        searchBar.accessibilityIdentifier = "book-search-bar"
        view.addSubview(searchBar)

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.keyboardDismissMode = .onDrag
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 60
        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            hdr.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 18),
            hdr.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            hdr.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),

            searchBar.topAnchor.constraint(equalTo: hdr.bottomAnchor, constant: 8),
            searchBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            searchBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),

            tableView.topAnchor.constraint(equalTo: searchBar.bottomAnchor, constant: 4),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        if !initialQuery.isEmpty {
            activeQuery = initialQuery
            onSearch?(initialQuery)
        } else {
            updateEmptyState()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if initialQuery.isEmpty && !Flags.fixture {
            searchBar.becomeFirstResponder()
        }
    }

    func updateResults(_ newGroups: [SearchGroup]) {
        groups = newGroups
        updateEmptyState()
        tableView.reloadData()
    }

    private func updateEmptyState() {
        if !groups.isEmpty {
            tableView.backgroundView = nil
            return
        }
        var cfg = UIContentUnavailableConfiguration.search()
        cfg.text = activeQuery.isEmpty ? "Search This Book" : "No Matches"
        cfg.secondaryText = activeQuery.isEmpty
            ? "Find words or phrases across every chapter."
            : "No occurrences of “\(activeQuery)” were found."
        tableView.backgroundView = UIContentUnavailableView(configuration: cfg)
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
        let q = (searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        activeQuery = q
        onSearch?(q)
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        activeQuery = q
        if q.count >= 2 || q.isEmpty {
            onSearch?(q)
        }
    }

    func numberOfSections(in tableView: UITableView) -> Int {
        groups.count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        let g = groups[section]
        return "\(g.title) (\(g.matches.count))"
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        groups[section].matches.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "matchCell")
            ?? UITableViewCell(style: .default, reuseIdentifier: "matchCell")
        let excerpt = groups[indexPath.section].matches[indexPath.row].excerpt
        var cfg = cell.defaultContentConfiguration()
        cfg.attributedText = highlightedExcerpt(excerpt, query: activeQuery)
        cfg.textProperties.numberOfLines = 3
        cell.contentConfiguration = cfg
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        Haptics.light()
        let match = groups[indexPath.section].matches[indexPath.row]
        onSelectCfi?(match.cfi)
    }

    private func highlightedExcerpt(_ text: String, query: String) -> NSAttributedString {
        let attr = NSMutableAttributedString(
            string: text,
            attributes: [.font: UIFont.systemFont(ofSize: 14.5), .foregroundColor: UIColor.label]
        )
        guard !query.isEmpty else { return attr }
        let ns = text as NSString
        var searchRange = NSRange(location: 0, length: ns.length)
        while searchRange.location < ns.length {
            let found = ns.range(of: query, options: .caseInsensitive, range: searchRange)
            if found.location == NSNotFound { break }
            attr.addAttributes([
                .font: UIFont.systemFont(ofSize: 14.5, weight: .bold),
                .backgroundColor: UIColor.systemYellow.withAlphaComponent(0.35),
            ], range: found)
            let nextLoc = found.location + max(1, found.length)
            searchRange = NSRange(location: nextLoc, length: ns.length - nextLoc)
        }
        return attr
    }
}
