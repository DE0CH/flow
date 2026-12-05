import UIKit

// Native Search tab view controller paired with UISearchTab (iOS 26 detached glass Search orb)
// and UISearchController to search books and highlights across the library.

final class LibrarySearchController: UITableViewController, UISearchResultsUpdating {
    var onOpenBook: ((BookRecord, String?) -> Void)?

    private let searchController = UISearchController(searchResultsController: nil)
    private var matchingBooks: [BookRecord] = []
    private var matchingHighlights: [(book: BookRecord, annotation: Annotation)] = []
    private var query: String = ""

    init() {
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Search"
        navigationItem.largeTitleDisplayMode = .always

        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = "Books, authors, or highlights"
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true

        tableView.register(HighlightTableCell.self, forCellReuseIdentifier: HighlightTableCell.reuseID)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 60

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(refreshResults),
            name: .flowModelDidChange,
            object: nil
        )
        refreshResults()
    }

    func updateSearchResults(for searchController: UISearchController) {
        query = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        refreshResults()
    }

    @objc private func refreshResults() {
        let books = AppModel.shared.books
        if query.isEmpty {
            matchingBooks = books
            matchingHighlights = []
        } else {
            let needle = query.lowercased()
            matchingBooks = books.filter {
                $0.displayTitle.lowercased().contains(needle) ||
                $0.displayAuthor.lowercased().contains(needle)
            }
            matchingHighlights = books.flatMap { book in
                book.annotations
                    .filter {
                        $0.text.lowercased().contains(needle) ||
                        ($0.notes?.lowercased().contains(needle) ?? false)
                    }
                    .map { (book, $0) }
            }
        }

        if matchingBooks.isEmpty && matchingHighlights.isEmpty {
            var cfg = UIContentUnavailableConfiguration.search()
            cfg.secondaryText = "Try searching for a book title, author, or highlight quote."
            contentUnavailableConfiguration = cfg
        } else {
            contentUnavailableConfiguration = nil
        }
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        var count = 0
        if !matchingBooks.isEmpty { count += 1 }
        if !matchingHighlights.isEmpty { count += 1 }
        return count
    }

    private func isBooksSection(_ section: Int) -> Bool {
        !matchingBooks.isEmpty && section == 0
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if isBooksSection(section) {
            return query.isEmpty ? "Library" : "Books"
        }
        return "Highlights & Notes"
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        isBooksSection(section) ? matchingBooks.count : matchingHighlights.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if isBooksSection(indexPath.section) {
            let cell = tableView.dequeueReusableCell(withIdentifier: "bookRow")
                ?? UITableViewCell(style: .subtitle, reuseIdentifier: "bookRow")
            let book = matchingBooks[indexPath.row]
            var cfg = cell.defaultContentConfiguration()
            cfg.text = book.displayTitle
            let cached = AppModel.shared.isBookCached(book.id)
            let author = book.displayAuthor.isEmpty ? (cached ? "Downloaded" : "In Cloud") : "\(book.displayAuthor) · \(book.progressPercent)%"
            cfg.secondaryText = author
            cfg.secondaryTextProperties.color = .secondaryLabel
            cfg.image = UIImage(systemName: cached ? "book.closed.fill" : "icloud.and.arrow.down")
            cfg.imageProperties.tintColor = cached ? .systemBlue : .secondaryLabel
            cell.contentConfiguration = cfg
            cell.accessoryType = .disclosureIndicator
            return cell
        } else {
            let cell = tableView.dequeueReusableCell(withIdentifier: HighlightTableCell.reuseID, for: indexPath) as! HighlightTableCell
            cell.configure(annotation: matchingHighlights[indexPath.row].annotation)
            return cell
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        Haptics.light()
        if isBooksSection(indexPath.section) {
            let book = matchingBooks[indexPath.row]
            onOpenBook?(book, nil)
        } else {
            let item = matchingHighlights[indexPath.row]
            onOpenBook?(item.book, item.annotation.cfi)
        }
    }
}
