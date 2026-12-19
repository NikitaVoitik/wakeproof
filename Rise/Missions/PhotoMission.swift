import SwiftUI
import UIKit
import Vision

/// Reference photos for the Photo mission, kept in Application Support. Matching
/// uses on-device Vision feature prints: nothing leaves the phone.
///
/// Each photo and its print are also kept in the Keychain, so a Photo mission still
/// works after Rise is deleted and reinstalled (the files are rewritten on first use).
enum PhotoStore {
    private static let vault = KeychainVault()

    private static var folder: URL {
        let url = URL.applicationSupportDirectory.appending(path: "RisePhotos", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func imageURL(_ id: String) -> URL { folder.appending(path: "\(id).jpg") }
    private static func printURL(_ id: String) -> URL { folder.appending(path: "\(id).print") }

    /// The photo's two files, each with its Keychain account.
    private static func files(_ id: String) -> [(url: URL, account: String)] {
        [(imageURL(id), "photo.\(id).jpg"), (printURL(id), "photo.\(id).print")]
    }

    /// Brings back files a reinstall wiped, from the Keychain copy.
    private static func restoreIfMissing(_ id: String) {
        for file in files(id) where !FileManager.default.fileExists(atPath: file.url.path) {
            guard let data = vault.read(file.account) else { continue }
            try? data.write(to: file.url, options: .completeFileProtectionUntilFirstUserAuthentication)
        }
    }

    /// Copies photos saved before the Keychain backup existed.
    static func backUp(_ ids: [String]) {
        for id in ids {
            for file in files(id) where vault.read(file.account) == nil {
                guard let data = try? Data(contentsOf: file.url) else { continue }
                vault.write(data, file.account)
            }
        }
    }

    /// Saves the reference photo and its feature print. Returns its ID.
    static func save(_ image: UIImage) async -> String? {
        let id = UUID().uuidString
        let small = normalized(image, maxSide: 1024)
        guard let jpeg = small.jpegData(compressionQuality: 0.8) else { return nil }
        let printData: Data? = await Task.detached(priority: .userInitiated) {
            guard let print = featurePrint(of: small) else { return nil }
            return try? NSKeyedArchiver.archivedData(withRootObject: print, requiringSecureCoding: true)
        }.value
        guard let printData else { return nil }
        do {
            try jpeg.write(to: imageURL(id), options: .completeFileProtectionUntilFirstUserAuthentication)
            try printData.write(to: printURL(id), options: .completeFileProtectionUntilFirstUserAuthentication)
        } catch {
            return nil
        }
        vault.write(jpeg, "photo.\(id).jpg")
        vault.write(printData, "photo.\(id).print")
        return id
    }

    static func thumbnail(_ id: String) -> UIImage? {
        restoreIfMissing(id)
        return UIImage(contentsOfFile: imageURL(id).path)
    }

    static func delete(_ id: String) {
        for file in files(id) {
            try? FileManager.default.removeItem(at: file.url)
            vault.delete(file.account)
        }
    }

    /// Distance between the reference and a new photo: about 0 for the same view,
    /// larger the more it differs. nil if either can't be read.
    static func distance(from id: String, to image: UIImage) async -> Float? {
        restoreIfMissing(id)
        let url = printURL(id)
        let small = normalized(image, maxSide: 1024)
        return await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url),
                  let reference = try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: data),
                  let candidate = featurePrint(of: small) else { return nil }
            var d: Float = 0
            do { try candidate.computeDistance(&d, to: reference) } catch { return nil }
            return d
        }.value
    }

    nonisolated private static func featurePrint(of image: UIImage) -> VNFeaturePrintObservation? {
        guard let cg = image.cgImage else { return nil }
        let request = VNGenerateImageFeaturePrintRequest()
        request.imageCropAndScaleOption = .scaleFill
        try? VNImageRequestHandler(cgImage: cg, orientation: .up).perform([request])
        return request.results?.first
    }

    /// Upright and at most `maxSide` points, so Vision and storage see the same pixels.
    nonisolated private static func normalized(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

extension MissionStep {
    /// Largest feature-print distance that still counts as the same spot.
    var photoThreshold: Float {
        switch difficulty { case .easy: 0.8; case .normal: 0.65; case .hard: 0.5 }
    }
}

/// Go to the spot you photographed at setup and take the same picture.
struct PhotoMissionView: View {
    let step: MissionStep
    let photoID: String
    let onComplete: () -> Void

    @State private var shooting = false
    @State private var checking = false
    @State private var lastCloseness: Double?
    @State private var kicks = 0
    @State private var badge: String?
    @ScaledMetric(relativeTo: .title) private var thumbHeight: CGFloat = 220

    /// Distances above this read as "nothing alike" on the meter.
    private let scale: Float = 1.2

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 8)
            Text("Take this photo again")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Palette.ink)
            if let image = PhotoStore.thumbnail(photoID) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: min(thumbHeight, 300))
                    .clipShape(.rect(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.faint, lineWidth: 1))
                    .accessibilityLabel("Your reference photo")
            }
            Text("Same spot, same angle.")
                .font(.subheadline)
                .foregroundStyle(Palette.pencil)

            if let lastCloseness {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Not quite — get closer to the same view")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Palette.warn)
                    GeometryReader { geo in
                        let need = CGFloat(1 - step.photoThreshold / scale)
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.key)
                            Capsule().fill(Palette.signal).frame(width: geo.size.width * CGFloat(lastCloseness))
                            Rectangle().fill(Palette.ink).frame(width: 2).offset(x: geo.size.width * need)
                        }
                    }
                    .frame(height: 8)
                    .accessibilityElement()
                    .accessibilityLabel("Match")
                    .accessibilityValue("\(Int(lastCloseness * 100)) percent, needs \(Int((1 - step.photoThreshold / scale) * 100))")
                }
                .padding(.horizontal, 24)
                .modifier(Kick(animatableData: CGFloat(kicks)))
            }

            Spacer(minLength: 8)
            Button { shooting = true } label: {
                Group {
                    if checking {
                        ProgressView().tint(Palette.onSignal)
                    } else {
                        Label(lastCloseness == nil ? "Take photo" : "Try again", systemImage: "camera.fill")
                    }
                }
                .font(.title3.weight(.semibold))
                .foregroundStyle(Palette.onSignal)
                .frame(maxWidth: .infinity, minHeight: 60)
                .background(Palette.signal, in: .rect(cornerRadius: 18))
            }
            .buttonStyle(.plain)
            .disabled(checking)
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
        .sensoryFeedback(.error, trigger: kicks)
        .successBadge(badge)
        .fullScreenCover(isPresented: $shooting) {
            DarkroomCamera(title: "Same spot, same angle", reference: PhotoStore.thumbnail(photoID)) { image in
                shooting = false
                if let image { Task { await check(image) } }
            }
        }
    }

    private func check(_ image: UIImage) async {
        checking = true
        defer { checking = false }
        guard let d = await PhotoStore.distance(from: photoID, to: image) else { return }
        if d <= step.photoThreshold {
            badge = "That's the spot!"
            Task {
                try? await Task.sleep(for: SuccessTiming.beat)
                onComplete()
            }
        } else {
            lastCloseness = Double(max(0, min(1, 1 - d / scale)))
            withAnimation(.linear(duration: 0.3)) { kicks += 1 }
            AccessibilityNotification.Announcement("Not a match yet").post()
        }
    }
}
