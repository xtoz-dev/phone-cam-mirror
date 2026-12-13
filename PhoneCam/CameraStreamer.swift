import AVFoundation
import CoreImage
import ImageIO
import Network
import UIKit

/// Kamera-Ausgabe immer im "nativen" Sensor-Format liefern; gedreht wird danach per Software.
func applyNativeOrientation(_ c: AVCaptureConnection) {
    if #available(iOS 17.0, *) {
        if c.isVideoRotationAngleSupported(0) { c.videoRotationAngle = 0 }
    } else if c.isVideoOrientationSupported {
        c.videoOrientation = .landscapeRight
    }
}

/// Nimmt Kamerabilder auf, dreht sie passend zur Handy-Lage, kodiert sie als JPEG und
/// schickt sie per TCP an den PC. Protokoll: [4 Byte Laenge (big endian)][JPEG] pro Bild.
final class CameraStreamer: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    @Published var status = "Nicht verbunden"
    @Published var connected = false
    @Published var fps = 0
    @Published var preview: UIImage?      // genau das Bild, das der PC bekommt

    let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "phonecam.queue", qos: .userInteractive)
    private let ciContext = CIContext()
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private var orientationObserver: NSObjectProtocol?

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
    private var frameIndex = 0
    private var lastFPS = CACurrentMediaTime()
    private var deviceOrientation: UIDeviceOrientation = .portrait
    private var orientationMode = 0        // 0 = Auto (Handy-Lage), 1 = Hochformat, 2 = Querformat
    private var turns = 0                  // zusaetzliche 90-Grad-Drehungen im Uhrzeigersinn
    private var mirror = false

    // MARK: Kamera

    func startCamera(fullHD: Bool, quality: Double) {
        DispatchQueue.main.async { self.startOrientationUpdates() }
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

    func setFullHD(_ on: Bool) { queue.async { self.fullHD = on; self.configureSession() } }
    func setQuality(_ q: Double) { queue.async { self.quality = CGFloat(q) } }

    func setLayout(mode: Int, turns: Int, mirror: Bool) {
        queue.async {
            self.orientationMode = mode
            self.turns = ((turns % 4) + 4) % 4
            self.mirror = mirror
        }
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
        if let c = output.connection(with: .video) { applyNativeOrientation(c) }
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

    // MARK: Handy-Lage (Hoch/Quer) per Sensor

    private func startOrientationUpdates() {   // Main-Thread
        guard orientationObserver == nil else { return }
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        reportOrientation()
        orientationObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.reportOrientation() }
    }

    private func reportOrientation() {
        let o = UIDevice.current.orientation
        guard o.isPortrait || o.isLandscape else { return }   // flach liegend ignorieren
        queue.async { self.deviceOrientation = o }
    }

    /// Dreht das Sensorbild aufrecht (je nach Handy-Lage), plus manuelle Drehung/Spiegelung.
    private func upright(_ src: CIImage) -> CIImage {
        let o: UIDeviceOrientation
        switch orientationMode {
        case 1: o = .portrait
        case 2: o = .landscapeLeft
        default: o = deviceOrientation
        }
        let exif: CGImagePropertyOrientation
        switch o {
        case .portrait:           exif = .right
        case .portraitUpsideDown: exif = .left
        case .landscapeRight:     exif = .down
        default:                  exif = .up      // landscapeLeft = Sensor-Ausrichtung
        }
        var img = src.oriented(exif)
        for _ in 0..<turns { img = img.oriented(.right) }
        if mirror { img = img.oriented(.upMirrored) }
        return img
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

    // MARK: Bilder verarbeiten und senden

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        frameIndex += 1
        let wantSend = ready && inFlight < 2 && tcp != nil   // Netz hinkt hinterher -> Bild ueberspringen
        let wantPreview = frameIndex % 2 == 0
        guard wantSend || wantPreview else { return }

        let image = upright(CIImage(cvPixelBuffer: pixels))

        if wantPreview {
            let s = 640 / max(image.extent.width, image.extent.height, 1)
            let small = image.transformed(by: CGAffineTransform(scaleX: s, y: s))
            if let cg = ciContext.createCGImage(small, from: small.extent) {
                let ui = UIImage(cgImage: cg)
                DispatchQueue.main.async { self.preview = ui }
            }
        }

        guard wantSend, let tcp = tcp else { return }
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
