import AVFAudio
import SwiftUI

@main
struct SmartKeyboardApp: App {
    var body: some Scene {
        WindowGroup { SetupView() }
    }
}

struct SetupView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var keyInput = ""
    @State private var keyStatus = ""
    @State private var micPermission = AVAudioApplication.shared.recordPermission
    @State private var sample = "i has went to the store yesterday and buyed three apple"

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let isWide = usesTwoColumns(width: geometry.size.width)
                Group {
                    if isWide {
                        HStack(spacing: 0) {
                            Form { setupSections }
                            Form { trySection }
                        }
                    } else {
                        Form {
                            setupSections
                            trySection
                        }
                    }
                }
                .background(Color(.systemGroupedBackground).ignoresSafeArea())
                .navigationBarTitleDisplayMode(isWide ? .inline : .automatic)
            }
            .navigationTitle("Smart Keyboard")
            .onAppear(perform: refreshKeyStatus)
        }
    }

    /// Only an open iPhone Duo is regular in both directions, so other iPhones keep one column.
    private func usesTwoColumns(width: CGFloat) -> Bool {
        horizontalSizeClass == .regular && verticalSizeClass == .regular && width >= 760
    }

    @ViewBuilder private var setupSections: some View {
        keySection
        micSection
        keyboardSection
    }

    private var keySection: some View {
        Section {
            SecureField("Paste your key (sk-…)", text: $keyInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Save key") { saveKey() }
                .disabled(keyInput.isEmpty)
            if APIKeyStore.savedKey != nil {
                Button("Remove saved key", role: .destructive) {
                    APIKeyStore.remove()
                    refreshKeyStatus()
                }
            }
        } header: {
            Text("1. OpenAI API key")
        } footer: {
            Text(keyStatus)
        }
    }

    private var micSection: some View {
        Section {
            switch micPermission {
            case .granted:
                Label("Microphone allowed", systemImage: "checkmark.circle.fill")
            case .denied:
                Button("Allow the microphone in Settings") { openSettings() }
            default:
                Button("Allow the microphone") {
                    AVAudioApplication.requestRecordPermission { _ in
                        Task { @MainActor in micPermission = AVAudioApplication.shared.recordPermission }
                    }
                }
            }
        } header: {
            Text("2. Microphone")
        }
    }

    private var keyboardSection: some View {
        Section {
            Button("Open Settings") { openSettings() }
        } header: {
            Text("3. Turn on the keyboard")
        } footer: {
            Text("If you land on the main page, go to Apps, then Smart Keyboard. Tap Keyboards, turn on Smart Keyboard, then turn on Allow Full Access. The keyboard needs it to reach OpenAI and use the mic.")
        }
    }

    private var trySection: some View {
        Section {
            TextField("Type here", text: $sample, axis: .vertical)
                .lineLimit(3...8)
                .accessibilityIdentifier("sample")
        } header: {
            Text("4. Try it")
        } footer: {
            Text("Hold the globe key and pick Smart Keyboard. Text is sent to OpenAI only when you tap Proofread or Rewrite, and audio only when you dictate.")
        }
    }

    private func saveKey() {
        if APIKeyStore.save(keyInput) {
            keyInput = ""
            refreshKeyStatus()
        } else {
            keyStatus = "That key could not be saved. Check it and try again."
        }
    }

    private func refreshKeyStatus() {
        if APIKeyStore.savedKey != nil {
            keyStatus = "Key saved in this iPhone's Keychain."
        } else if APIKeyStore.buildKey != nil {
            keyStatus = "Using the key from Secrets.xcconfig."
        } else {
            keyStatus = "No key yet."
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }
}
