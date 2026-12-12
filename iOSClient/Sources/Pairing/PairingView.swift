import SharedKit
import SwiftUI

struct PairingView: View {
    @ObservedObject var connection: AkibaruConnection

    enum Mode: String, CaseIterable, Identifiable {
        case scanQR = "Scan QR"
        case manual = "Manual"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .scanQR
    @State private var hostInput: String = ""
    @State private var portInput: String = String(PairingPayload.defaultPort)
    @State private var tokenInput: String = ""
    @State private var hostNameInput: String = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Picker("Pairing Mode", selection: $mode) {
                    ForEach(Mode.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .onChange(of: mode) { _, _ in
                    Haptics.selection()
                    errorMessage = nil
                }

                if let errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                    .padding(12)
                    .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal)
                }

                if mode == .scanQR {
                    scannerSection
                } else {
                    manualFormSection
                }
            }
            .padding(.top, 8)
            .background(AkibaruTheme.groupedBackground.ignoresSafeArea())
            .navigationTitle("Pair Mac")
            .navigationBarTitleDisplayMode(.large)
        }
    }

    private var scannerSection: some View {
        VStack(spacing: 16) {
            ZStack {
                QRScannerView(
                    onCodeScanned: { code in
                        handleScannedCode(code)
                    },
                    onError: { message in
                        errorMessage = message
                    }
                )

                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.85), lineWidth: 2.5)
                    .frame(width: 220, height: 220)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 340)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal)

            VStack(spacing: 4) {
                Text("Scan the QR code in AkibaruHost")
                    .font(.headline)
                Text("Open AkibaruHost from your Mac menu bar and point your camera at the pairing QR code.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 28)

            Spacer()
        }
    }

    private var manualFormSection: some View {
        Form {
            Section("Mac Host Address") {
                TextField("Tailscale or LAN IP (e.g. 100.64.0.12)", text: $hostInput)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("Port", text: $portInput)
                    .keyboardType(.numberPad)

                TextField("Host Name (Optional)", text: $hostNameInput)
            }

            Section("Authentication") {
                SecureField("Pairing Token", text: $tokenInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Section {
                Button {
                    submitManualPairing()
                } label: {
                    HStack {
                        Spacer()
                        Text("Connect to Mac")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
            }
        }
    }

    private func handleScannedCode(_ code: String) {
        guard let payload = PairingPayload(urlString: code) else {
            Haptics.notification(.error)
            errorMessage = "Invalid QR code. Expected an akibaru://pair URL from MacHost."
            return
        }
        errorMessage = nil
        Haptics.notification(.success)
        connection.pair(with: payload)
    }

    private func submitManualPairing() {
        let trimmedHost = hostInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedToken = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = hostNameInput.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedHost.isEmpty else {
            Haptics.notification(.warning)
            errorMessage = "Please enter your Mac's Tailscale or LAN IP address."
            return
        }
        guard let port = Int(portInput.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...65535).contains(port) else {
            Haptics.notification(.warning)
            errorMessage = "Please enter a valid port number (1–65535)."
            return
        }
        guard !trimmedToken.isEmpty else {
            Haptics.notification(.warning)
            errorMessage = "Please enter the pairing token from AkibaruHost."
            return
        }

        let payload = PairingPayload(
            host: trimmedHost,
            port: port,
            token: trimmedToken,
            hostName: trimmedName.isEmpty ? trimmedHost : trimmedName
        )
        errorMessage = nil
        Haptics.notification(.success)
        connection.pair(with: payload)
    }
}
