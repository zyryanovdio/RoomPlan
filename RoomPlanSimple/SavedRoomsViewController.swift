/*
See LICENSE folder for this sample's licensing information.

Abstract:
View controller for displaying and managing saved room scans.
*/

import UIKit

final class SavedRoomsViewController: UITableViewController, UISearchResultsUpdating {
    var onChange: (() -> Void)?

    private let storage: RoomStorageManager
    private let search = UISearchController(searchResultsController: nil)
    private var rooms: [SavedRoom] = []
    private var filteredRooms: [SavedRoom] = []
    private var selectedIDs = Set<UUID>()
    private var didCheckMigration = false

    private var selection: [SavedRoom] {
        rooms.filter { selectedIDs.contains($0.id) }
    }

    init(storage: RoomStorageManager) {
        self.storage = storage
        super.init(style: .insetGrouped)
    }

    convenience init() { self.init(storage: .shared) }

    required init?(coder: NSCoder) {
        storage = .shared
        super.init(coder: coder)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        definesPresentationContext = true
        clearsSelectionOnViewWillAppear = false
        tableView.accessibilityIdentifier = "library.list"
        tableView.register(SavedRoomCell.self, forCellReuseIdentifier: SavedRoomCell.reuseIdentifier)
        tableView.keyboardDismissMode = .onDrag
        tableView.allowsMultipleSelectionDuringEditing = true
        refreshControl = UIRefreshControl()
        refreshControl?.addTarget(self, action: #selector(refresh), for: .valueChanged)

        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        search.hidesNavigationBarDuringPresentation = false
        search.searchBar.searchTextField.accessibilityIdentifier = "library.search"
        navigationItem.preferredSearchBarPlacement = .stacked
        navigationItem.hidesSearchBarWhenScrolling = false
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        loadRooms()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !didCheckMigration {
            didCheckMigration = true
            if AppSettings.shared.iCloudSyncEnabled { refresh() }
        }
    }

    @objc private func refresh() {
        defer { refreshControl?.endRefreshing() }
        let previous = rooms.map(\.id)
        do {
            let migrated = try storage.migrateToICloud()
            loadRooms()
            if migrated > 0 || previous != rooms.map(\.id) { onChange?() }
        } catch {
            // Earlier rooms may already have been copied before the failure.
            loadRooms()
            if previous != rooms.map(\.id) { onChange?() }
            showError(error.localizedDescription)
        }
    }

    private func loadRooms() {
        rooms = storage.getSavedRooms()
        selectedIDs.formIntersection(rooms.map(\.id))
        if rooms.isEmpty {
            search.isActive = false
            search.searchBar.text = nil
            navigationItem.searchController = nil
            setEditing(false, animated: false)
        } else {
            navigationItem.searchController = search
        }
        applyFilter()
    }

    func updateSearchResults(for searchController: UISearchController) {
        applyFilter()
    }

    private func applyFilter() {
        let query = search.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        filteredRooms = query.isEmpty ? rooms : rooms.filter {
            $0.name.localizedStandardContains(query) || $0.notes?.localizedStandardContains(query) == true
        }
        tableView.reloadData()
        // A row number has no identity across search results or an iCloud refresh.
        if isEditing {
            for (index, room) in filteredRooms.enumerated() where selectedIDs.contains(room.id) {
                tableView.selectRow(at: IndexPath(row: index, section: 0), animated: false, scrollPosition: .none)
            }
        }
        if rooms.isEmpty {
            var empty = UIContentUnavailableConfiguration.empty()
            empty.image = UIImage(systemName: "square.3.layers.3d")
            empty.imageProperties.tintColor = .systemBlue
            empty.text = L10n.SavedRooms.empty.localized
            contentUnavailableConfiguration = empty
        } else if filteredRooms.isEmpty {
            var empty = UIContentUnavailableConfiguration.search()
            empty.text = "library.noResults".localized
            contentUnavailableConfiguration = empty
        } else {
            contentUnavailableConfiguration = nil
        }
        updateActions()
    }

    // MARK: - Selection

    private func updateActions() {
        if isEditing {
            title = selectedIDs.isEmpty ? L10n.SavedRooms.selectRooms.localized
                : L10n.SavedRooms.selectedCount.localized(selectedIDs.count)
            navigationItem.leftBarButtonItem = nil
            navigationItem.rightBarButtonItem = UIBarButtonItem(
                barButtonSystemItem: .cancel, target: self, action: #selector(toggleSelection))
        } else {
            title = L10n.SavedRooms.title.localized
            let close = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(closeLibrary))
            close.accessibilityIdentifier = "library.close"
            navigationItem.leftBarButtonItem = close
            let select = UIBarButtonItem(image: UIImage(systemName: "checklist"), style: .plain,
                                         target: self, action: #selector(toggleSelection))
            select.accessibilityLabel = L10n.SavedRooms.selectRooms.localized
            select.accessibilityIdentifier = "library.select"
            navigationItem.rightBarButtonItem = filteredRooms.isEmpty ? nil : select
        }

        guard isEditing, !selectedIDs.isEmpty else {
            navigationController?.setToolbarHidden(true, animated: view.window != nil)
            return
        }
        let delete = UIBarButtonItem(barButtonSystemItem: .trash, target: self, action: #selector(deleteSelection))
        delete.tintColor = .systemRed
        delete.accessibilityLabel = L10n.SavedRooms.deleteSelected.localized
        delete.accessibilityIdentifier = "library.delete"
        let export = UIBarButtonItem(barButtonSystemItem: .action, target: self, action: #selector(exportSelection(_:)))
        export.accessibilityLabel = L10n.SavedRooms.exportSelected.localized
        export.accessibilityIdentifier = "library.export"
        var items = [delete, UIBarButtonItem.flexibleSpace()]
        if selectedIDs.count == 1 {
            let edit = UIBarButtonItem(title: L10n.Common.edit.localized, style: .plain,
                                       target: self, action: #selector(editSelection))
            edit.accessibilityIdentifier = "library.edit"
            items.append(contentsOf: [edit, .flexibleSpace()])
        }
        items.append(export)
        setToolbarItems(items, animated: false)
        navigationController?.setToolbarHidden(false, animated: true)
    }

    @objc private func closeLibrary() {
        navigationController?.presentingViewController?.dismiss(animated: true)
    }

    @objc private func toggleSelection() {
        search.searchBar.resignFirstResponder()
        selectedIDs.removeAll()
        setEditing(!isEditing, animated: true)
        applyFilter()
    }

    @objc private func editSelection() {
        if let room = selection.first { editRoom(room) }
    }

    @objc private func deleteSelection() {
        confirmDelete(selection)
    }

    @objc private func exportSelection(_ sender: UIBarButtonItem) {
        let selected = selection
        guard !selected.isEmpty else { return }
        do {
            let folder = try storage.exportMultipleRooms(selected)
            let share = UIActivityViewController(activityItems: [folder], applicationActivities: nil)
            share.popoverPresentationController?.barButtonItem = sender
            share.completionWithItemsHandler = { [weak self] _, _, _, error in
                try? FileManager.default.removeItem(at: folder)
                if let error { self?.showError(error.localizedDescription) }
            }
            showFromLibrary(share)
        } catch {
            showError(error.localizedDescription)
        }
    }

    // MARK: - Editing

    private func confirmDelete(_ selected: [SavedRoom]) {
        guard let first = selected.first else { return }
        let title: String
        let message: String
        if selected.count == 1 {
            title = L10n.SavedRooms.DeleteConfirm.title.localized
            message = L10n.SavedRooms.DeleteConfirm.message.localized(first.name)
        } else {
            title = L10n.SavedRooms.DeleteSelected.title.localized
            let names = selected.prefix(5).map(\.name).joined(separator: "\n")
            message = L10n.SavedRooms.DeleteSelected.message.localized(selected.count)
                + "\n\n" + names + (selected.count > 5 ? "\n…" : "")
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Common.cancel.localized, style: .cancel))
        alert.addAction(UIAlertAction(title: L10n.Common.delete.localized, style: .destructive) { [weak self] _ in
            self?.deleteRooms(selected)
        })
        showFromLibrary(alert)
    }

    private func deleteRooms(_ selected: [SavedRoom]) {
        var failures: [String] = []
        for room in selected {
            do {
                try storage.deleteRoom(room)
                selectedIDs.remove(room.id)
            } catch {
                failures.append("\(room.name)\n\(error.localizedDescription)")
            }
        }
        if failures.isEmpty { setEditing(false, animated: true) }
        loadRooms()
        if failures.count < selected.count { onChange?() }
        if !failures.isEmpty {
            showError(failures.joined(separator: "\n\n"), title: L10n.SavedRooms.deleteError.localized)
        }
    }

    private func editRoom(_ room: SavedRoom) {
        let alert = UIAlertController(title: L10n.Common.edit.localized, message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = room.name
            field.placeholder = L10n.SavedRooms.roomNamePlaceholder.localized
            field.accessibilityLabel = field.placeholder
            field.accessibilityIdentifier = "library.name"
            field.clearButtonMode = .whileEditing
            field.autocapitalizationType = .sentences
        }
        alert.addTextField { field in
            field.text = room.notes
            field.placeholder = "library.notes".localized
            field.accessibilityLabel = field.placeholder
            field.accessibilityIdentifier = "library.notes"
            field.clearButtonMode = .whileEditing
            field.autocapitalizationType = .sentences
        }
        alert.addAction(UIAlertAction(title: L10n.Common.cancel.localized, style: .cancel))
        let save = UIAlertAction(title: L10n.Common.save.localized, style: .default) { [weak self, weak alert] _ in
            guard let self, let fields = alert?.textFields else { return }
            var edited = room
            edited.name = fields[0].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? room.name
            let notes = fields[1].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            edited.notes = notes.isEmpty ? nil : notes
            do {
                try self.storage.updateRoom(edited)
                self.selectedIDs.removeAll()
                self.setEditing(false, animated: true)
                self.loadRooms()
                self.onChange?()
            } catch {
                self.loadRooms()
                self.showError(error.localizedDescription)
            }
        }
        alert.addAction(save)
        alert.preferredAction = save
        if let name = alert.textFields?.first {
            name.addAction(UIAction { [weak name, weak save] _ in
                save?.isEnabled = name?.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            }, for: .editingChanged)
        }
        showFromLibrary(alert)
    }

    private func showError(_ message: String, title: String = L10n.Common.error.localized) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Common.ok.localized, style: .default))
        showFromLibrary(alert)
    }

    private func showFromLibrary(_ screen: UIViewController) {
        search.searchBar.resignFirstResponder()
        let presenter: UIViewController = search.isActive ? search : self
        // A failed edit or share can report its error while its sheet is closing.
        if let sheet = presenter.presentedViewController, sheet.isBeingDismissed,
           let transition = sheet.transitionCoordinator,
           transition.animate(alongsideTransition: nil, completion: { [weak self] _ in
               self?.showFromLibrary(screen)
           }) { return }
        presenter.present(screen, animated: true)
    }

    // MARK: - Table

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        filteredRooms.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: SavedRoomCell.reuseIdentifier, for: indexPath)
        let room = filteredRooms[indexPath.row]
        (cell as? SavedRoomCell)?.configure(with: room, preview: storage.getFloorPlanURL(for: room))
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let room = filteredRooms[indexPath.row]
        if isEditing {
            selectedIDs.insert(room.id)
            updateActions()
        } else {
            tableView.deselectRow(at: indexPath, animated: true)
            let viewer = UINavigationController(rootViewController: RoomViewerViewController(savedRoom: room, storage: storage))
            viewer.modalPresentationStyle = .fullScreen
            showFromLibrary(viewer)
        }
    }

    override func tableView(_ tableView: UITableView, didDeselectRowAt indexPath: IndexPath) {
        guard isEditing else { return }
        selectedIDs.remove(filteredRooms[indexPath.row].id)
        updateActions()
    }

    override func tableView(_ tableView: UITableView,
                            trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard !isEditing else { return nil }
        let room = filteredRooms[indexPath.row]
        let delete = UIContextualAction(style: .destructive, title: L10n.Common.delete.localized) { [weak self] _, _, done in
            done(false)
            self?.confirmDelete([room])
        }
        delete.image = UIImage(systemName: "trash")
        let edit = UIContextualAction(style: .normal, title: L10n.Common.edit.localized) { [weak self] _, _, done in
            done(true)
            self?.editRoom(room)
        }
        edit.image = UIImage(systemName: "pencil")
        edit.backgroundColor = .systemBlue
        let actions = UISwipeActionsConfiguration(actions: [delete, edit])
        actions.performsFirstActionWithFullSwipe = false
        return actions
    }
}

private final class SavedRoomCell: UITableViewCell {
    static let reuseIdentifier = "SavedRoomCell"
    private var thumbnail: Task<Void, Never>?

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnail?.cancel()
    }

    func configure(with room: SavedRoom, preview: URL?) {
        thumbnail?.cancel()
        accessibilityIdentifier = "library.room.\(room.id)"
        accessoryType = .disclosureIndicator
        var content = UIListContentConfiguration.subtitleCell()
        content.directionalLayoutMargins.top = 14
        content.directionalLayoutMargins.bottom = 14
        content.imageToTextPadding = 14
        content.textToSecondaryTextVerticalPadding = 5
        content.text = room.name
        content.textProperties.font = .preferredFont(forTextStyle: .headline)
        content.textProperties.adjustsFontForContentSizeCategory = true
        content.textProperties.numberOfLines = 0

        let area = room.floorArea > 0 ? L10n.SavedRooms.area.localized(room.floorArea) : ""
        let size = [area, room.dimensionsSummary].filter { !$0.isEmpty }.joined(separator: "  ·  ")
        let details: [String?] = [size.isEmpty ? room.summary : size, room.formattedDate, room.notes]
        content.secondaryText = details.compactMap { $0 }.joined(separator: "\n")
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .subheadline)
        content.secondaryTextProperties.adjustsFontForContentSizeCategory = true
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.numberOfLines = 0
        content.image = UIImage(systemName: room.roomType.librarySymbol)
        content.imageProperties.preferredSymbolConfiguration = .init(textStyle: .title2)
        content.imageProperties.tintColor = .systemBlue
        content.imageProperties.cornerRadius = 12
        content.imageProperties.reservedLayoutSize = CGSize(width: 58, height: 58)
        content.imageProperties.maximumSize = CGSize(width: 58, height: 58)
        contentConfiguration = content

        guard let preview else { return }
        thumbnail = Task { [weak self] in
            guard let image = UIImage(contentsOfFile: preview.path),
                  let small = await image.byPreparingThumbnail(ofSize: CGSize(width: 174, height: 174)),
                  !Task.isCancelled, var current = self?.contentConfiguration as? UIListContentConfiguration else { return }
            current.image = small
            self?.contentConfiguration = current
        }
    }
}

private extension RoomTypeDetector.RoomType {
    var librarySymbol: String {
        switch self {
        case .kitchen: return "stove"
        case .bedroom: return "bed.double"
        case .bathroom: return "shower"
        case .livingRoom: return "sofa"
        case .diningRoom: return "fork.knife"
        case .office: return "desktopcomputer"
        case .unknown: return "square.3.layers.3d"
        }
    }
}
