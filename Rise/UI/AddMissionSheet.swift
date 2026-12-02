import SwiftUI

/// Every mission with what it asks of you, so choosing one doesn't take a
/// practice run. Picking one adds it to the end of the chain at Normal.
struct AddMissionSheet: View {
    let chosen: Set<MissionKind>
    let hasCode: Bool
    let hasPhoto: Bool
    let onPick: (MissionKind) -> Void

    @Environment(\.dismiss) private var dismiss

    private static let groups: [(String, [(MissionKind, String)])] = [
        ("Mind", [
            (.math, "Sums on a big keypad."),
            (.memory, "A pattern of tiles lights up. Tap it back."),
            (.order, "Numbers scattered on a grid. Tap them in order."),
            (.typing, "Copy a line of random words."),
        ]),
        ("Body & room", [
            (.shake, "Shake the phone hard, again and again."),
            (.walk, "Get out of bed and take steps."),
            (.photo, "Photograph a spot in another room, like the sink."),
            (.scan, "Scan a barcode you keep away from the bed."),
        ]),
        ("Gentle", [
            (.none, "Press and hold the lens."),
        ]),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Self.groups, id: \.0) { title, missions in
                        Stamp(title)
                            .padding(.top, 12)
                            .padding(.leading, 4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(missions, id: \.0) { kind, blurb in
                            row(kind, blurb)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
            .background(Palette.desk.ignoresSafeArea())
            .navigationTitle("Add a mission")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func row(_ kind: MissionKind, _ blurb: String) -> some View {
        let added = chosen.contains(kind)
        let needsCamera = (kind == .scan && !CodeScannerView.isAvailable) || (kind == .photo && !DarkroomCamera.isAvailable)
        let disabled = added || needsCamera
        let note: String? = added ? "In this alarm"
            : needsCamera ? "Needs a camera"
            : kind == .scan && !hasCode ? "You'll scan your code next"
            : kind == .photo && !hasPhoto ? "You'll take the photo next"
            : nil
        return Button {
            onPick(kind)
            dismiss()
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: added ? "checkmark" : kind.systemImage)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(added ? Palette.ok : disabled ? Palette.tertiary : Palette.signal)
                    .frame(width: 44, height: 44)
                    .background(added ? Palette.ok.opacity(0.12) : Palette.raised, in: .rect(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(kind.title)
                        .font(.headline)
                        .foregroundStyle(disabled ? Palette.pencil : Palette.ink)
                    Text(blurb)
                        .font(.subheadline)
                        .foregroundStyle(Palette.pencil)
                        .fixedSize(horizontal: false, vertical: true)
                    if let note {
                        Text(note)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(added ? Palette.ok : needsCamera ? Palette.warn : Palette.signalText)
                    } else if kind.hasDifficulty {
                        Text("Default: \(MissionStep(kind: kind).detail)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Palette.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.paper, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.rule, lineWidth: 1))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel("\(kind.title). \(blurb)")
        .accessibilityValue(note ?? "")
    }
}
