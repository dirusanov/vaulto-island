import AppKit
@preconcurrency import AVFoundation
import SwiftUI

/// Зеркало: веб-камера в острове, чтобы проверить себя перед звонком.
/// Камера работает только пока вкладка на экране — onAppear/onDisappear.
@MainActor
final class CameraMirror: ObservableObject {
    static let shared = CameraMirror()

    enum Status: Equatable { case idle, starting, running, denied, noCamera }

    @Published private(set) var status: Status = .idle
    let session = AVCaptureSession()
    private var configured = false
    private let queue = DispatchQueue(label: "islet.camera")

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            run()
        case .notDetermined:
            status = .starting
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor in
                    if granted { self.run() } else { self.status = .denied }
                }
            }
        default:
            status = .denied
        }
    }

    func stop() {
        guard status == .running || status == .starting else { return }
        status = .idle
        let session = self.session
        queue.async { if session.isRunning { session.stopRunning() } }
        log("mirror: камера выключена")
    }

    private func run() {
        if !configured {
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
                    ?? AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else {
                status = .noCamera
                return
            }
            session.beginConfiguration()
            session.sessionPreset = .high
            session.addInput(input)
            session.commitConfiguration()
            configured = true
        }
        status = .running
        let session = self.session
        queue.async { if !session.isRunning { session.startRunning() } }
        log("mirror: камера включена")
    }
}

/// Превью камеры, отзеркаленное как в FaceTime.
struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        if let connection = layer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        view.layer = layer
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct MirrorTabView: View {
    @ObservedObject private var mirror = CameraMirror.shared
    var height: CGFloat = 200

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Island.cardRadius, style: .continuous).fill(Island.fill)
            switch mirror.status {
            case .running:
                CameraPreview(session: mirror.session)
                    .clipShape(RoundedRectangle(cornerRadius: Island.cardRadius, style: .continuous))
                    .transition(.opacity)
            case .idle, .starting:
                ProgressView().controlSize(.small)
            case .denied:
                message(L("Нет доступа к камере", "No camera access"),
                        button: L("Открыть настройки", "Open Settings")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                }
            case .noCamera:
                message(L("Камера не найдена", "No camera found"), button: nil) {}
            }
        }
        .frame(height: height)
        .onAppear { mirror.start() }
        .onDisappear { mirror.stop() }
    }

    private func message(_ text: String, button: String?, action: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "video.slash")
                .font(.system(size: 20))
                .foregroundStyle(Island.tertiary)
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Island.secondary)
            if let button {
                Button(action: action) {
                    Text(button)
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background(Capsule().fill(Island.fillStrong))
                }
                .buttonStyle(PressableStyle())
            }
        }
    }
}
