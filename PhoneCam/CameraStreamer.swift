import AVFoundation
import CoreImage
import ImageIO
import Network
import UIKit

/// Kamera immer im Querformat (Sensor-Ausrichtung) ausgeben.
func applyLandscape(_ c: AVCaptureConnection) {
    if #available(iOS 17.0, *) {
        if c.isVideoRotationAngleSupported(0) { c.videoRotationAngle = 0 }
    } else if c.isVideoOrientationSupported {
        c.videoOrientation = .landscapeRight
    }
}

/// Nimmt Kamerabilder auf, kodiert sie als JPEG und schickt sie per TCP an den PC.
/// Protokoll: [4 Byte Laenge (big endian)][JPEG-Daten] pro Bild.
final class CameraStreamer: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    @Published var status = "Nicht verbunden"
    @Published var connected = false
    @Published var fps = 0

    let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "phonecam.queue", qos: .userInteractive)
    private let ciContext = CIContext()
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    // Die folgenden Variablen werden nur auf `queue` benutzt.
    private var tcp: NWConnection?
    private var ready = false
    private var inFlight = 0
    private var position: AVCaptureDevice.Position = .back
    private var device: AVCaptureDevice?
    private var fullHD = false
    private var quality: CGFloat = 0.7
    private var configured = false
    private var frames = 0
    private var lastFPS = CACurrentMediaTime()

    // MARK: Kamera

    func startCamera(fullHD: Bool, quality: Double) {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            guard granted else {
                DispatchQueue.main.async { self.status = "Kein Kamerazugriff (Einstellungen)" }
                return
            }
            self.queue.async {
                self.fullHD = fullHD
                self.quality = CGFloat(quality)
                self.configureSession()
                if !self.session.isRunning { self.session.startRunning() }
            }
        }
    }

    func switchCamera() {
        queue.async {
            self.position = (self.position == .back) ? .front : .back
            self.configureSession()
        }
    }

    func setFullHD(_ on: Bool) {
        queue.async { self.fullHD = on; self.configureSession() }
    }

    func setQuality(_ q: Double) {
        queue.async { self.quality = CGFloat(q) }
    }

    private func configureSession() {
        session.beginConfiguration()
        let preset: AVCaptureSession.Preset = fullHD ? .hd1920x1080 : .hd1280x720
        if session.canSetSessionPreset(preset) { session.sessionPreset = preset }

        session.inputs.forEach { session.removeInput($0) }
        device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
        if let device = device,
           let input = try? AVCaptureDeviceInput(device: device),
           session.canAddInput(input) {
            session.addInput(input)
        }

        if !configured {
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true   // alte Bilder verwerfen = wenig Delay
            output.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(output) { session.addOutput(output); configured = true }
        }
        if let c = output.connection(with: .video) { applyLandscape(c) }
        session.commitConfiguration()

        // 30 FPS festlegen (nach commit, sonst setzt das Preset es zurueck)
        if let device = device {
            do {
                try device.lockForConfiguration()
                device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
                device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
                device.unlockForConfiguration()
            } catch {}
        }
    }

    // MARK: Netzwerk

    func connect(host: String, port: String) {
        guard let p = UInt16(port), let nwPort = NWEndpoint.Port(rawValue: p), !host.isEmpty else {
            status = "Ungueltige IP/Port"
            return
        }
        disconnect()
        let params = NWParameters.tcp
        if let opts = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
            opts.noDelay = true   // Nagle aus = kein kuenstliches Warten
        }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        conn.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.ready = true
                DispatchQueue.main.async { self.status = "Verbunden"; self.connected = true }
            case .failed(let e):
                self.ready = false
                DispatchQueue.main.async { self.status = "Fehler: \(e.localizedDescription)"; self.connected = false }
            case .waiting(let e):
                DispatchQueue.main.async { self.status = "Warte: \(e.localizedDescription)" }
            case .cancelled:
                self.ready = false
                DispatchQueue.main.async { self.status = "Getrennt"; self.connected = false }
            default:
                break
            }
        }
        status = "Verbinde..."
        queue.async {
            self.inFlight = 0
            self.tcp = conn
            conn.start(queue: self.queue)
        }
    }

    func disconnect() {
        queue.async {
            self.ready = false
            self.tcp?.cancel()
            self.tcp = nil
        }
    }

    // MARK: Bilder senden

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        // Laeuft auf `queue`. Wenn das Netz hinterherhinkt, Bild einfach ueberspringen.
        guard ready, inFlight < 2, let tcp = tcp,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let image = CIImage(cvPixelBuffer: pixels)
        let key = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        guard let jpeg = ciContext.jpegRepresentation(of: image, colorSpace: colorSpace,
                                                      options: [key: quality]) else { return }

        var length = UInt32(jpeg.count).bigEndian
        var packet = Data(bytes: &length, count: 4)
        packet.append(jpeg)

        inFlight += 1
        tcp.send(content: packet, completion: .contentProcessed { [weak self] _ in
            self?.inFlight -= 1   // Completion laeuft ebenfalls auf `queue`
        })

        frames += 1
        let now = CACurrentMediaTime()
        if now - lastFPS >= 1 {
            let n = frames
            frames = 0
            lastFPS = now
            DispatchQueue.main.async { self.fps = n }
        }
    }
}
