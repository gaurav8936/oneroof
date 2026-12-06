import PhotosUI
import UIKit
import SwiftUI
import UniformTypeIdentifiers

// LAB-2682 · Attach images and screenshots: the image goes to the Mac (the bridge saves it with the Mac app's pasted
// images) and its path is typed into the session, no Enter, so you add your words and send. Nothing goes to a cloud.

@MainActor @Observable
final class AttachModel {
    struct Item: Identifiable {
        let id = UUID()
        let thumb: UIImage?
        var state: State
        enum State { case sending, done, failed(String) }
    }
    var items: [Item] = []
    var busy: Bool { items.contains { if case .sending = $0.state { return true } else { return false } } }

    /// Sends each image in order (paths land in the prompt in the order picked).
    func send(_ images: [Data], to sessionId: String, client: BridgeClient, typePath: Bool = true,
              collected: ((String) -> Void)? = nil) async {
        for data in images {
            let (body, mime) = Self.prepare(data)
            let item = Item(thumb: UIImage(data: data).map { $0.preparingThumbnail(of: CGSize(width: 120, height: 120)) ?? $0 }, state: .sending)
            items.append(item)
            do {
                let a = try await client.attach(sessionId, data: body, mime: mime, type: typePath)
                set(item.id, .done)
                collected?(a.path)
            } catch {
                set(item.id, .failed(error.localizedDescription))
            }
        }
        try? await Task.sleep(for: .seconds(2))
        items.removeAll { if case .done = $0.state { return true } else { return false } }
    }

    private func set(_ id: UUID, _ s: Item.State) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].state = s }
    }

    /// PNG and JPEG go as they are (screenshots stay sharp); HEIC goes as is too (the Mac converts it); anything
    /// over 18 MB is re-encoded as JPEG.
    static func prepare(_ data: Data) -> (Data, String) {
        let mime = mimeType(data)
        if data.count > 18_000_000, let img = UIImage(data: data), let j = img.jpegData(compressionQuality: 0.8) {
            return (j, "image/jpeg")
        }
        return (data, mime)
    }

    static func mimeType(_ d: Data) -> String {
        let b = [UInt8](d.prefix(12))
        if b.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if b.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if b.starts(with: [0x47, 0x49, 0x46]) { return "image/gif" }
        if b.count >= 12, String(bytes: b[4..<12], encoding: .ascii)?.hasPrefix("ftyphei") == true
            || String(bytes: b[4..<12], encoding: .ascii)?.hasPrefix("ftypmif1") == true { return "image/heic" }
        return "image/jpeg"
    }
}

/// The 📎 button: Photos (newest first: the latest screenshot is one tap), Files, Camera, Paste image.
struct AttachButton: View {
    @Environment(AppModel.self) private var model
    let sessionId: String
    var attach: AttachModel
    var onPath: ((String) -> Void)? = nil
    var typePath = true
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var showCamera = false
    @State private var picked: [PhotosPickerItem] = []

    var body: some View {
        Menu {
            Button { showPhotos = true } label: { Label("Photos & screenshots", systemImage: "photo.on.rectangle") }
            Button { showCamera = true } label: { Label("Camera", systemImage: "camera") }
                .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            Button { showFiles = true } label: { Label("Files", systemImage: "folder") }
            if UIPasteboard.general.hasImages {
                Button { pasteImage() } label: { Label("Paste image", systemImage: "doc.on.clipboard") }
            }
        } label: {
            Image(systemName: "paperclip")
        }
        .accessibilityLabel("Attach an image")
        .photosPicker(isPresented: $showPhotos, selection: $picked, maxSelectionCount: 6, matching: .images,
                      preferredItemEncoding: .current)
        .onChange(of: picked) {
            let items = picked
            picked = []
            guard !items.isEmpty else { return }
            Task {
                var datas: [Data] = []
                for i in items { if let d = try? await i.loadTransferable(type: Data.self) { datas.append(d) } }
                await upload(datas)
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { r in
            guard case .success(let urls) = r else { return }
            let datas = urls.compactMap { u -> Data? in
                let ok = u.startAccessingSecurityScopedResource()
                defer { if ok { u.stopAccessingSecurityScopedResource() } }
                return try? Data(contentsOf: u)
            }
            Task { await upload(datas) }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { img in
                if let d = img.jpegData(compressionQuality: 0.85) { Task { await upload([d]) } }
            }
            .ignoresSafeArea()
        }
    }

    private func pasteImage() {
        let datas = (UIPasteboard.general.images ?? []).compactMap { $0.pngData() }
        Task { await upload(datas) }
    }

    private func upload(_ datas: [Data]) async {
        guard let c = model.client(forId: sessionId), !datas.isEmpty else { return }
        await attach.send(datas, to: sessionId, client: c, typePath: typePath, collected: onPath)
    }
}

/// Thumbnails with a spinner while they go to the Mac.
struct AttachStrip: View {
    var attach: AttachModel
    var body: some View {
        if !attach.items.isEmpty {
            HStack(spacing: 6) {
                ForEach(attach.items) { item in
                    ZStack {
                        if let t = item.thumb { Image(uiImage: t).resizable().scaledToFill() } else { Color.gray }
                        switch item.state {
                        case .sending: ProgressView().tint(.white).padding(4).background(.black.opacity(0.45), in: Circle())
                        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).background(Circle().fill(.white))
                        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                if let failed = attach.items.compactMap({ if case .failed(let m) = $0.state { return m } else { return nil } }).first {
                    Text(failed).font(.caption2).foregroundStyle(.orange).lineLimit(2)
                }
                Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.ultraThinMaterial)
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.onImage(img) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
