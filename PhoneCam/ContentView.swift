import SwiftUI

struct ContentView: View {
    @StateObject private var streamer = CameraStreamer()
    @AppStorage("host") private var host = ""
    @AppStorage("port") private var port = "5000"
    @AppStorage("quality") private var quality = 0.7
    @AppStorage("fullHD") private var fullHD = false
    @AppStorage("mode") private var mode = 0        // 0 Auto, 1 Hoch, 2 Quer
    @AppStorage("turns") private var turns = 0
    @AppStorage("mirror") private var mirror = false
    @State private var showControls = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(streamer.connected ? Color.green : Color.red)
                        .frame(width: 10, height: 10)
                    Text(streamer.connected ? "\(streamer.status) · \(streamer.fps) FPS" : streamer.status)
                        .font(.footnote.bold())
                    Spacer()
                    Text("Bild tippen = Menue an/aus").font(.caption2).opacity(0.6)
                }
                .padding(8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))

                // Vorschau = exakt das Bild, das am PC ankommt
                Group {
                    if let img = streamer.preview {
                        Image(uiImage: img).resizable().scaledToFit()
                    } else {
                        Text("Kamera startet...").foregroundColor(.gray)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation { showControls.toggle() } }

                if showControls { controls }
            }
            .padding()
        }
        .preferredColorScheme(.dark)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true   // Display bleibt an
            streamer.startCamera(fullHD: fullHD, quality: quality)
            applyLayout()
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: fullHD) { streamer.setFullHD($0) }
        .onChange(of: quality) { streamer.setQuality($0) }
        .onChange(of: mode) { _ in applyLayout() }
        .onChange(of: turns) { _ in applyLayout() }
        .onChange(of: mirror) { _ in applyLayout() }
    }

    private func applyLayout() {
        streamer.setLayout(mode: mode, turns: turns, mirror: mirror)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                TextField("PC-IP, z.B. 192.168.1.20", text: $host)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .textFieldStyle(.roundedBorder)
                TextField("Port", text: $port)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 70)
            }
            Button {
                if streamer.connected {
                    streamer.disconnect()
                } else {
                    streamer.connect(host: host.trimmingCharacters(in: .whitespaces), port: port)
                }
            } label: {
                Text(streamer.connected ? "Trennen" : "Verbinden").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(streamer.connected ? .red : .blue)

            Picker("Ausrichtung", selection: $mode) {
                Text("Auto").tag(0)
                Text("Hochformat").tag(1)
                Text("Querformat").tag(2)
            }
            .pickerStyle(.segmented)

            HStack(spacing: 14) {
                Button { turns = (turns + 1) % 4 } label: {
                    Label("Drehen", systemImage: "rotate.right")
                }
                Toggle("Spiegeln", isOn: $mirror).fixedSize()
                Spacer()
                Button { streamer.switchCamera() } label: {
                    Label("Kamera", systemImage: "camera.rotate")
                }
            }
            HStack(spacing: 14) {
                Toggle("1080p", isOn: $fullHD).fixedSize()
                Text("Qualitaet").font(.caption)
                Slider(value: $quality, in: 0.3...0.95)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
