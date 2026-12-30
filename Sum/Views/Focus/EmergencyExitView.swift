import SwiftUI

/// Ends a work block early once a random phrase is typed exactly, without pasting (from the Focus app). A window on
/// the Mac, a sheet on iPhone and iPad; the timer is shared, so it ends the block on every device.
struct EmergencyExitView: View {
    static let windowID = "emergency-exit"

    @Environment(\.dismiss) private var dismiss
    @State private var phrase = Self.randomPhrase(length: 200)
    @State private var typed = ""

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 44))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(SumTheme.negative)
                Text("Emergency exit")
                    .font(SumType.title)
                Text("This ends blocking now: the planned session, locked timer or scheduled block holding it on. Your timer keeps running, without blocking; stop it if you're done. Type the text below exactly. Pasting isn't allowed.")
                    .font(SumType.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(phrase)
                    .font(SumType.body.monospaced())
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(SumTheme.subtleFill, in: RoundedRectangle.sum(SumTheme.compactRadius))
                TextField("Type the text above", text: $typed)
                    .textFieldStyle(.roundedBorder)
                    .font(SumType.body.monospaced())
                    .autocorrectionDisabled()
                    .onChange(of: typed) { old, new in
                        // Pasting isn't allowed: any jump of more than 2 characters clears the field.
                        if new.count - old.count > 2 { typed = "" }
                    }
                // How far along the phrase you are; orange the moment a character is wrong.
                let onTrack = phrase.hasPrefix(typed)
                Text("\(typed.count) of \(phrase.count)")
                    .font(SumType.caption.monospacedDigit())
                    .foregroundStyle(onTrack ? Color.secondary : SumTheme.negative)
                    .contentTransition(.numericText(value: Double(typed.count)))
                    .animation(SumMotion.snappy, value: typed.count)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Exit Block") {
                    #if os(macOS)
                    FocusScheduler.shared.emergencyExit()
                    #else
                    FocusTimerController.shared.emergencyExit()
                    #endif
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(typed != phrase)
            }
            .controlSize(.large)
        }
        .padding(24)
        #if os(macOS)
        .frame(width: 440)
        #else
        .frame(maxWidth: 440)
        #endif
        // Nothing to exit once committed blocking is over.
        .onChange(of: FocusTimerController.shared.isLocked) { _, locked in
            if !locked { dismiss() }
        }
    }

    /// Random lowercase letters and digits in groups of five, as in Focus's Engine.emergencyPhrase.
    static func randomPhrase(length: Int) -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        let chars = (0..<max(length, 0)).map { _ in String(alphabet.randomElement()!) }
        return stride(from: 0, to: chars.count, by: 5)
            .map { chars[$0..<min($0 + 5, chars.count)].joined() }
            .joined(separator: " ")
    }
}
