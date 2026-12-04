import AVFoundation
import ServiceManagement
import SwiftUI

// MARK: - Controls

/// One hardware control on the camera, optionally paired with an "auto" switch.
struct Control: Identifiable {
    struct Auto { let unit: Int32; let selector: Int32; let on: Int32; let off: Int32 }

    let id: String
    let label: String
    let unit: Int32
    let selector: Int32
    let length: Int32
    var auto: Auto? = nil
    var format: (Double) -> String = { String(Int($0)) }
    var ends: (String, String)? = nil
}

let lightControls: [Control] = [
    Control(id: "whiteBalance", label: "Color temperature", unit: Int32(UVC_PROCESSING_UNIT), selector: 0x0A, length: 2,
            auto: .init(unit: Int32(UVC_PROCESSING_UNIT), selector: 0x0B, on: 1, off: 0),
            format: { "\(Int($0)) K" }, ends: ("Warm", "Cool")),
    Control(id: "exposure", label: "Exposure", unit: Int32(UVC_CAMERA_TERMINAL), selector: 0x04, length: 4,
            auto: .init(unit: Int32(UVC_CAMERA_TERMINAL), selector: 0x02, on: 2, off: 1),
            format: { _ in "" }, ends: ("Darker", "Brighter")),
    Control(id: "brightness", label: "Brightness", unit: Int32(UVC_PROCESSING_UNIT), selector: 0x02, length: 2),
    Control(id: "contrast", label: "Contrast", unit: Int32(UVC_PROCESSING_UNIT), selector: 0x03, length: 2),
    Control(id: "saturation", label: "Saturation", unit: Int32(UVC_PROCESSING_UNIT), selector: 0x07, length: 2),
]

let focusControl = Control(id: "focus", label: "Focus", unit: Int32(UVC_CAMERA_TERMINAL), selector: 0x06, length: 2,
                           auto: .init(unit: Int32(UVC_CAMERA_TERMINAL), selector: 0x08, on: 1, off: 0),
                           format: { _ in "" }, ends: ("Far", "Near"))

let allControls = lightControls + [focusControl]

// MARK: - Model

/// Holds the wanted settings, writes them to the camera and re-applies them whenever the
/// camera reconnects (the C1 forgets everything when unplugged).
@MainActor
final class CameraModel: ObservableObject {
    @Published var connected = false
    @Published var values: [String: Double] = [:]
    @Published var autos: [String: Bool] = [:]
    @Published var ranges: [String: ClosedRange<Double>] = [:]
    private var defaults: [String: Double] = [:]
    private let store = UserDefaults.standard

    init() {
        refresh()
        let center = NotificationCenter.default
        center.addObserver(forName: AVCaptureDevice.wasConnectedNotification, object: nil, queue: .main) { [weak self] _ in
            // Give the camera a moment to come up before talking to it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.refresh() }
        }
        center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.connected = uvc_available() != 0 }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.refresh() }
        }
    }

    /// Reads ranges from the camera, then pushes the saved settings to it.
    func refresh() {
        connected = uvc_available() != 0
        guard connected else { return }
        for control in allControls {
            var min: Int32 = 0, max: Int32 = 0, def: Int32 = 0, cur: Int32 = 0
            guard uvc_get(control.unit, control.selector, Int32(UVC_GET_MIN), control.length, &min) == 0,
                  uvc_get(control.unit, control.selector, Int32(UVC_GET_MAX), control.length, &max) == 0 else { continue }
            uvc_get(control.unit, control.selector, Int32(UVC_GET_DEF), control.length, &def)
            ranges[control.id] = Double(min)...Double(max)
            defaults[control.id] = Double(def)

            let hasCurrent = uvc_get(control.unit, control.selector, Int32(UVC_GET_CUR), control.length, &cur) == 0
            values[control.id] = store.object(forKey: "value.\(control.id)") as? Double ?? Double(hasCurrent ? cur : def)
            if let auto = control.auto {
                var mode: Int32 = 0
                let cameraAuto = uvc_get(auto.unit, auto.selector, Int32(UVC_GET_CUR), 1, &mode) == 0 ? mode == auto.on : true
                autos[control.id] = store.object(forKey: "auto.\(control.id)") as? Bool ?? cameraAuto
            }
            apply(control)
        }
        watchUsage()
    }

    /// The C1 resets white balance and exposure to auto whenever an app starts streaming from it,
    /// so re-apply our settings each time another app (Zoom, Meet, …) picks up or releases the camera.
    private var usageObservation: NSKeyValueObservation?
    private func watchUsage() {
        guard let device = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified)
            .devices.first(where: { $0.localizedName.localizedCaseInsensitiveContains("Opal C1") }) else { return }
        // The camera also resets when an app lets go of it, so re-apply on both edges.
        usageObservation = device.observe(\.isInUseByAnotherApplication, options: [.new]) { [weak self] _, _ in
            for delay in [0.5, 1.5, 3.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.applyAll() }
            }
        }
    }

    func applyAll() {
        allControls.forEach(apply)
    }

    func value(_ control: Control) -> Binding<Double> {
        Binding(get: { self.values[control.id] ?? 0 }, set: { newValue in
            self.values[control.id] = newValue
            self.store.set(newValue, forKey: "value.\(control.id)")
            self.apply(control)
        })
    }

    func isAuto(_ control: Control) -> Binding<Bool> {
        Binding(get: { self.autos[control.id] ?? true }, set: { newValue in
            self.autos[control.id] = newValue
            self.store.set(newValue, forKey: "auto.\(control.id)")
            self.apply(control)
        })
    }

    func reset() {
        for control in allControls {
            store.removeObject(forKey: "value.\(control.id)")
            store.removeObject(forKey: "auto.\(control.id)")
            values[control.id] = defaults[control.id]
            if control.auto != nil { autos[control.id] = true }
            apply(control)
        }
    }

    private func apply(_ control: Control) {
        if let auto = control.auto {
            let on = autos[control.id] ?? true
            uvc_set(auto.unit, auto.selector, 1, on ? auto.on : auto.off)
            if on { return }   // the manual value is only accepted while auto is off
        }
        if let value = values[control.id] {
            uvc_set(control.unit, control.selector, control.length, Int32(value.rounded()))
        }
    }
}

// MARK: - Preview

final class Preview: ObservableObject, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "preview")
    var onStarted: (@MainActor () -> Void)?

    private var wanted = false   // only touched on `queue`

    func start() {
        queue.async { self.wanted = true }
        AVCaptureDevice.requestAccess(for: .video) { granted in
            if granted { self.run() }
        }
    }

    private func run() {
        queue.async {
            guard self.wanted else { return }   // closed while macOS was asking for access
            if self.session.inputs.isEmpty {
                guard let device = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified)
                    .devices.first(where: { $0.localizedName.localizedCaseInsensitiveContains("Opal C1") }),
                      let input = try? AVCaptureDeviceInput(device: device),
                      self.session.canAddInput(input) else { return }
                self.session.sessionPreset = .hd1280x720
                self.session.addInput(input)
                // Mirror the preview only; other apps still get the normal image.
                for connection in self.session.connections where connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = true
                }
            }
            self.session.startRunning()
            // Some cameras reset controls when streaming starts; re-apply to be safe.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.onStarted?() }
        }
    }

    func stop() {
        queue.async {
            self.wanted = false
            self.session.stopRunning()
            self.session.inputs.forEach(self.session.removeInput)
        }
    }
}

struct PreviewView: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: - UI

struct ControlRow: View {
    @ObservedObject var model: CameraModel
    let control: Control

    var body: some View {
        let isAuto = control.auto != nil && (model.autos[control.id] ?? true)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(control.label)
                Spacer()
                if !isAuto, let value = model.values[control.id] {
                    Text(control.format(value)).monospacedDigit().foregroundStyle(.secondary)
                }
                if control.auto != nil {
                    Toggle("Auto", isOn: model.isAuto(control)).toggleStyle(.switch).controlSize(.mini)
                }
            }
            if let range = model.ranges[control.id] {
                Slider(value: model.value(control), in: range) {
                    EmptyView()
                } minimumValueLabel: {
                    Text(control.ends?.0 ?? "").font(.caption2).foregroundStyle(.secondary)
                } maximumValueLabel: {
                    Text(control.ends?.1 ?? "").font(.caption2).foregroundStyle(.secondary)
                }
                .controlSize(.small)
                .disabled(isAuto)
            }
        }
    }
}

struct ContentView: View {
    @ObservedObject var model: CameraModel
    let finder: Finder
    @StateObject private var preview = Preview()
    @AppStorage("showPreview") private var showPreview = true
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(finder.lights) { LightView(light: $0) }
            if !finder.lights.isEmpty { Divider() }
            if !model.connected {
                Label("Opal C1 not connected", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                Button("Try again") { model.refresh() }
            } else {
                if showPreview {
                    PreviewView(session: preview.session)
                        .frame(width: 348, height: 196)   // full menu width; a flexible height gets squeezed to nothing
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .onAppear { finder.previewStarted(); preview.onStarted = { model.applyAll() }; preview.start() }
                        .onDisappear { preview.stop(); finder.previewStopped() }
                }
                Text("Camera").font(.headline)
                ForEach(lightControls) { ControlRow(model: model, control: $0) }
                Divider()
                ControlRow(model: model, control: focusControl)
            }
            Divider()
            HStack {
                Toggle("Preview", isOn: $showPreview).toggleStyle(.checkbox)
                Toggle("Open at login", isOn: Binding(
                    get: { openAtLogin },
                    set: { on in
                        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                        openAtLogin = SMAppService.mainApp.status == .enabled
                    }
                )).toggleStyle(.checkbox)
                Spacer()
                Button("Reset") { model.reset() }
                Button("Quit") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(16)
        .frame(width: 380)
        .onAppear { finder.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in finder.refresh() }
    }
}

@main
struct OpalControlApp: App {
    @StateObject private var model = CameraModel()
    @State private var finder: Finder

    init() {
        let f = Finder()
        _finder = State(initialValue: f)
        if CommandLine.arguments.contains("--check") { Task { await check(f) } } else { f.watchMonitor(); Task { await f.watchCamera() } }
    }

    var body: some Scene {
        MenuBarExtra("Opal", systemImage: "camera.aperture") {
            ContentView(model: model, finder: finder)
        }
        .menuBarExtraStyle(.window)
    }
}
