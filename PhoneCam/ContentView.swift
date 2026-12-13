import SwiftUI
import AVFoundation

struct ContentView: View {
    @StateObject private var streamer = CameraStreamer()
    @AppStorage("host") private var host = ""
    @AppStorage("port") private var port = "5000"
    @AppStorage("quality") private var quality = 0.7
    @AppStorage("fullHD") private var fullHD = false
    @State private var showControls = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreview(session: streamer.session)
                .ignoresSafeArea()
                .onTapGesture { withAnimation { showControls.toggle() } }

            VStack {
                HStack(spacing: 8) {
                    Circle()
                        .fill(streamer.connected ? Color.green : Color.red)
                        .frame(width: 10, height: 10)
                    Text(streamer.connected ? "\(streamer.status) · \(streamer.fps) FPS" : streamer.status)
                        .font(.footnote.bold())
                    Spacer()
                    Text("Tippen = Menue an/aus").font(.caption2).opacity(0.6)
                }
                .padding(8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))

                Spacer()

                if showControls { controls }
            }
            .padding()
        }
        .preferredColorScheme(.dark)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true   // Display bleibt an
            streamer.startCamera(fullHD: fullHD, quality: quality)
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: fullHD) { streamer.setFullHD($0) }
        .onChange(of: quality) { streamer.setQuality($0) }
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
                    .frame(width: 80)
                Button(streamer.connected ? "Trennen" : "Verbinden") {
                    if streamer.connected {
                        streamer.disconnect()
                    } else {
                        streamer.connect(host: host.trimmingCharacters(in: .whitespaces), port: port)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(streamer.connected ? .red : .blue)
            }
            HStack(spacing: 16) {
                Button { streamer.switchCamera() } label: {
                    Label("Kamera wechseln", systemImage: "camera.rotate")
                }
                Toggle("1080p", isOn: $fullHD).fixedSize()
                HStack {
                    Text("Qualitaet").font(.caption)
                    Slider(value: $quality, in: 0.3...0.95)
                }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: Kamera-Vorschau

final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let c = previewLayer.connection { applyLandscape(c) }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspect
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}
