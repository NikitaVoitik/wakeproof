import SwiftUI
import UIKit

/// When this free-signed install stops opening, and how to renew it.
struct ExpirySheet: View {
    let expiry: Date
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    @State private var detent: PresentationDetent = .medium
    private let command = "./scripts/install.sh --renew"

    var body: some View {
        let remaining = expiry.timeIntervalSinceNow
        let tier = ExpiryTier(remaining: remaining)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Stamp(remaining <= 0 ? "Signing expired" : "Signing · \(expiryText(remaining))", color: tier.color)
                    Text(remaining <= 0 ? "Reinstall now" : "Reinstall by \(expiry.formatted(.dateTime.weekday(.wide).hour().minute()))")
                        .font(.title.bold())
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(remaining <= 0
                         ? "Meet Me Here can't open to stop backups. Scheduled alarms keep ringing until they finish."
                         : "After that, Meet Me Here can't open to stop backups. Scheduled alarms keep ringing until they finish.")
                        .font(.subheadline)
                        .foregroundStyle(Palette.pencil)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.trailing, 44)

                VStack(alignment: .leading, spacing: 10) {
                    Stamp("On your Mac, in the project folder")
                    Text(command)
                        .font(.system(.body, design: .monospaced).weight(.semibold))
                        .foregroundStyle(Palette.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    let buttons = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: 8))
                        : AnyLayout(HStackLayout(spacing: 8))
                    buttons {
                        Button {
                            UIPasteboard.general.string = command
                            copied = true
                        } label: {
                            Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                                .padding(.vertical, 4)
                                .frame(maxWidth: .infinity)
                        }
                        .sensoryFeedback(.success, trigger: copied)
                        ShareLink(item: command) {
                            Label("Send to Mac", systemImage: "square.and.arrow.up")
                                .padding(.vertical, 4)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.glass)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.desk, in: .rect(cornerRadius: 14))

                Text("Reinstalling keeps your alarms. If auto-renew is on, your Mac does this by itself when the phone is nearby. Meet Me Here also reminds you 48 h and 24 h before it expires.")
                    .font(.footnote)
                    .foregroundStyle(Palette.pencil)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
        }
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .padding(12)
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationBackground(Palette.paper)
        .onAppear { if typeSize.isAccessibilitySize { detent = .large } }
    }
}
