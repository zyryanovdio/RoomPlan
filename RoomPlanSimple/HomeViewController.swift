import RoomPlan
import QuickLook
import UniformTypeIdentifiers
import SwiftUI

@MainActor
final class HomeViewController: UIViewController, UIAdaptivePresentationControllerDelegate {
    private let library = HomeLibrary()
    private var previewFile: URL?

    override func viewDidLoad() {
        super.viewDidLoad()
        let screen = HomeScreen(library: library, supportsScan: RoomCaptureSession.isSupported) { [weak self] route in
            self?.open(route)
        }
        let host = UIHostingController(rootView: screen)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: .iCloudSyncToggled, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refresh()
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        refresh()
    }

    @objc private func refresh() {
        library.rooms = RoomStorageManager.shared.getSavedRooms()
    }

    private func open(_ route: HomeRoute) {
        guard presentedViewController == nil else { return }
        let screen: UIViewController
        switch route {
        case .scan:
            guard RoomCaptureSession.isSupported else { return }
            let storyboard = UIStoryboard(name: "Main", bundle: nil)
            let capture = storyboard.instantiateViewController(withIdentifier: "RoomCaptureViewNavigationController")
            capture.modalPresentationStyle = .fullScreen
            present(capture, animated: true)
            return
        case .file:
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.usdz], asCopy: true)
            picker.delegate = self
            present(picker, animated: true)
            return
        case .library:
            let rooms = SavedRoomsViewController()
            rooms.onChange = { [weak self] in self?.refresh() }
            screen = rooms
        case .settings:
            let settings = SettingsViewController(style: .insetGrouped)
            settings.onChange = { [weak self] in self?.refresh() }
            screen = settings
        case .guide, .help:
            let help = HelpViewController(style: .insetGrouped)
            if case .guide = route { help.opensScanningGuide = true }
            screen = help
        case .recent(let room):
            screen = RoomViewerViewController(savedRoom: room)
        case .example:
            do {
                let example = try ExampleRoom.prepare()
                screen = RoomViewerViewController(savedRoom: example.room, storage: example.storage, isExample: true)
            } catch {
                let alert = UIAlertController(title: L10n.Common.error.localized, message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: L10n.Common.ok.localized, style: .default))
                present(alert, animated: true)
                return
            }
        }
        let navigation = UINavigationController(rootViewController: screen)
        if screen is RoomViewerViewController {
            navigation.modalPresentationStyle = .fullScreen
        } else {
            navigation.sheetPresentationController?.prefersGrabberVisible = true
            navigation.presentationController?.delegate = self
        }
        present(navigation, animated: true)
    }
}

extension HomeViewController: UIDocumentPickerDelegate, QLPreviewControllerDataSource, @MainActor QLPreviewControllerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        previewFile = url
        let preview = QLPreviewController()
        preview.delegate = self
        preview.dataSource = self
        present(preview, animated: true)
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
        previewFile == nil ? 0 : 1
    }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        previewFile as NSURL? ?? NSURL()
    }

    func previewControllerDidDismiss(_ controller: QLPreviewController) {
        // The picker was asked for an isolated copy. Never modify the selected original.
        if let previewFile, previewFile.path.hasPrefix(FileManager.default.temporaryDirectory.path + "/") {
            try? FileManager.default.removeItem(at: previewFile)
        }
        previewFile = nil
    }
}

private enum HomeRoute {
    case file, scan, library, settings, guide, help, example, recent(SavedRoom)
}

@MainActor
private final class HomeLibrary: ObservableObject {
    @Published var rooms: [SavedRoom] = []
}

private struct HomeScreen: View {
    @ObservedObject var library: HomeLibrary
    let supportsScan: Bool
    let open: (HomeRoute) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    private var dark: Bool { scheme == .dark }
    private var accent: Color { dark ? Color(red: 0.41, green: 0.70, blue: 1) : Color(red: 0.06, green: 0.34, blue: 0.85) }
    private var panel: Color { Color(uiColor: .secondarySystemGroupedBackground) }

    var body: some View {
        GeometryReader { proxy in
            let split = proxy.size.width > 720 && proxy.size.width > proxy.size.height && !typeSize.isAccessibilitySize
            let inline = typeSize.isAccessibilitySize || proxy.size.height < 480
            ScrollView {
                VStack(spacing: 24) {
                    header
                    if split {
                        HStack(alignment: .top, spacing: 28) {
                            example
                            VStack(spacing: 24) {
                                rooms
                                scanAction
                            }
                        }
                    } else {
                        if library.rooms.isEmpty {
                            example
                            rooms
                        } else {
                            rooms
                            example
                        }
                        if inline { scanAction }
                    }
                }
                .frame(maxWidth: split ? 1040 : 660)
                .padding(.horizontal, proxy.size.width > 720 ? 36 : 20)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom) {
                if !split && !inline {
                    scanAction
                        .frame(maxWidth: 560)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .background(.regularMaterial)
                }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .tint(accent)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "viewfinder")
                .overlay(Image(systemName: "cube.fill").font(.system(size: 17)))
                .font(.system(size: 33, weight: .medium))
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            Text("RoomPlan")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .minimumScaleFactor(0.65)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            headerButton("questionmark", label: L10n.Help.title.localized, id: "home.help", route: .help)
            headerButton("gearshape", label: L10n.Settings.title.localized, id: "home.settings", route: .settings)
        }
    }

    private func headerButton(_ symbol: String, label: String, id: String, route: HomeRoute) -> some View {
        Button { open(route) } label: {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .frame(width: 44, height: 44)
                .background(panel, in: Circle())
        }
        .foregroundStyle(.primary)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private var example: some View {
        Button { open(.example) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Label("home.example".localized, systemImage: "cube")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.vertical, 7).padding(.horizontal, 12)
                    .background(panel.opacity(0.9), in: Capsule())
                    .padding([.top, .leading], 16)
                Image("ExamplePreview")
                    .resizable()
                    .scaledToFit()
                    .shadow(color: Color(red: 0.05, green: 0.14, blue: 0.32).opacity(dark ? 0.55 : 0.21), radius: 12, y: 12)
                    .frame(maxWidth: 600, maxHeight: 500)
                    .padding(.horizontal, 16)
                    .padding(.top, -12)
                    .frame(maxWidth: .infinity)
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ExampleRoom.title)
                            .font(.title2.bold())
                        Text(ExampleRoom.measurements)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(width: 44, height: 44)
                        .background(panel, in: Circle())
                }
                .padding(20)
            }
            .background {
                ZStack {
                    LinearGradient(colors: dark ? [Color(red: 0.09, green: 0.18, blue: 0.32), Color(red: 0.12, green: 0.14, blue: 0.19)]
                                   : [Color(red: 0.84, green: 0.91, blue: 1), Color(red: 0.94, green: 0.96, blue: 1)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Canvas { context, size in
                        var dots = Path()
                        for x in stride(from: 8, to: size.width, by: 16) {
                            for y in stride(from: 8, to: size.height, by: 16) {
                                dots.addEllipse(in: CGRect(x: x, y: y, width: 1.6, height: 1.6))
                            }
                        }
                        context.fill(dots, with: .color(accent.opacity(0.3)))
                    }
                    .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom))
                }
            }
            .clipShape(.rect(cornerRadius: 28))
            .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(accent.opacity(0.10)))
            .contentShape(.rect(cornerRadius: 28))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.example")
    }

    private var rooms: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("home.library".localized).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { open(.library) } label: {
                    HStack(spacing: 4) {
                        Text("home.all".localized)
                        Image(systemName: "chevron.forward").font(.footnote.bold())
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                }
                .accessibilityLabel(L10n.SavedRooms.title.localized)
                .accessibilityIdentifier("home.library")
            }
            VStack(spacing: 0) {
                if library.rooms.isEmpty {
                    Button { open(.file) } label: {
                        roomRow(icon: "folder", title: "home.openFile".localized, detail: "home.fileHint".localized)
                    }
                    .accessibilityIdentifier("home.openFile")
                } else {
                    ForEach(library.rooms.prefix(3)) { room in
                        if room.id != library.rooms.first?.id { Divider().padding(.leading, 76) }
                        Button { open(.recent(room)) } label: {
                            roomRow(icon: "square.3.layers.3d", title: room.name, detail: room.formattedDate, room: room)
                        }
                        .accessibilityIdentifier("home.recent.\(room.id)")
                    }
                    Divider().padding(.leading, 76)
                    Button { open(.file) } label: {
                        Label("home.openFile".localized, systemImage: "folder")
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .foregroundStyle(accent)
                    }
                    .accessibilityIdentifier("home.openFile")
                }
            }
            .buttonStyle(.plain)
            .background(panel, in: .rect(cornerRadius: 20))
        }
    }

    private func roomRow(icon: String, title: String, detail: String, room: SavedRoom? = nil) -> some View {
        HStack(spacing: 14) {
            RoomThumbnail(room: room, fallback: icon)
                .foregroundStyle(accent)
                .frame(width: 46, height: 46)
                .background(accent.opacity(0.09), in: .rect(cornerRadius: 13))
                .clipShape(.rect(cornerRadius: 13))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).lineLimit(2)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(.tertiary)
        }
        .padding(16)
        .contentShape(Rectangle())
    }

    private var scanAction: some View {
        VStack(spacing: 10) {
            Button { open(supportsScan ? .scan : .guide) } label: {
                Label(supportsScan ? L10n.Home.NewScan.title.localized : "home.scanGuide".localized,
                      systemImage: supportsScan ? "viewfinder" : "book")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 16)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .foregroundStyle(.white)
                    .background(Color(red: 0.08, green: 0.36, blue: 0.88), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(supportsScan ? "home.scan" : "home.guide")
            if !supportsScan {
                Text(L10n.Home.NewScan.noLidar.localized)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

private struct RoomThumbnail: View {
    let room: SavedRoom?
    let fallback: String
    @State private var thumbnail: UIImage?

    var body: some View {
        Group {
            if let thumbnail {
                Image(uiImage: thumbnail).resizable().scaledToFit()
            } else {
                Image(systemName: fallback).font(.title2)
            }
        }
        .task(id: room?.id) {
            guard let room, let url = RoomStorageManager.shared.getFloorPlanURL(for: room),
                  let image = UIImage(contentsOfFile: url.path) else { return }
            let preview = await image.byPreparingThumbnail(ofSize: CGSize(width: 138, height: 138))
            if !Task.isCancelled { thumbnail = preview }
        }
    }
}
