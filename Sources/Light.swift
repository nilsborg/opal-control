import SwiftUI
import CoreMediaIO

// Elgato local API: http://<host>:9123/elgato/lights. Temperature is in mireds, 143 (7000 K) to 344 (2900 K).
struct LightState: Codable, Equatable {
    var on: Int
    var brightness: Int
    var temperature: Int
}
struct Payload: Codable { var lights: [LightState] }

struct Preset {
    let name: String, brightness: Int, kelvin: Int
    var state: LightState { LightState(on: 1, brightness: brightness, temperature: Int((1e6 / Double(kelvin)).rounded())) }
}
let meeting = Preset(name: "Meeting", brightness: 100, kelvin: 4200)
let presets = [
    Preset(name: "Chill", brightness: 50, kelvin: 3000),
    Preset(name: "Normal", brightness: 70, kelvin: 3250),
    meeting,
]

// Whether any app is using the Opal; nil if it isn't connected. Reads status only, so needs no camera permission.
func opalActive() -> Bool? {
    func addr(_ selector: Int) -> CMIOObjectPropertyAddress {
        .init(mSelector: CMIOObjectPropertySelector(selector),
              mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
              mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }
    let system = CMIOObjectID(kCMIOObjectSystemObject)
    var list = addr(kCMIOHardwarePropertyDevices), size: UInt32 = 0, used: UInt32 = 0
    guard CMIOObjectGetPropertyDataSize(system, &list, 0, nil, &size) == 0, size > 0 else { return nil }
    var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
    guard CMIOObjectGetPropertyData(system, &list, 0, nil, size, &used, &ids) == 0 else { return nil }
    for id in ids.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size) {
        var nameAddr = addr(kCMIOObjectPropertyName), name: Unmanaged<CFString>?
        guard CMIOObjectGetPropertyData(id, &nameAddr, 0, nil, UInt32(MemoryLayout.size(ofValue: name)), &used, &name) == 0,
              let n = name?.takeRetainedValue() as String?, n.hasPrefix("Opal") else { continue }
        var runAddr = addr(kCMIODevicePropertyDeviceIsRunningSomewhere), running: UInt32 = 0
        guard CMIOObjectGetPropertyData(id, &runAddr, 0, nil, 4, &used, &running) == 0 else { continue }
        return running != 0
    }
    return nil
}

@MainActor @Observable
final class Light: Identifiable {
    let id: String
    let url: URL
    var state: LightState?
    var reachable = true
    private var sending = false
    private var dirty = false

    init(name: String, url: URL) { id = name; self.url = url }

    private func request(_ body: LightState? = nil) async throws -> LightState {
        var r = URLRequest(url: url, timeoutInterval: 4)
        if let body {
            r.httpMethod = "PUT"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONEncoder().encode(Payload(lights: [body]))
        }
        let (data, response) = try await URLSession.shared.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let s = try JSONDecoder().decode(Payload.self, from: data).lights.first
        else { throw URLError(.badServerResponse) }
        return s
    }

    func refresh() async {
        guard !sending else { return }
        do {
            let s = try await request()
            if !sending { state = s }
            reachable = true
        } catch { reachable = false }
    }

    // Latest value wins: one request in flight, so dragging a slider can't flood the light.
    func set(_ change: (inout LightState) -> Void) {
        guard var s = state else { return }
        change(&s)
        guard s != state else { return }
        state = s
        dirty = true
        guard !sending else { return }
        sending = true
        Task {
            while dirty, let s = state {
                dirty = false
                do { _ = try await request(s); reachable = true } catch { reachable = false }
            }
            sending = false
        }
    }

    func bind(_ key: WritableKeyPath<LightState, Int>) -> Binding<Double> {
        Binding(get: { Double(self.state?[keyPath: key] ?? 0) },
                set: { v in self.set { $0[keyPath: key] = Int(v.rounded()) } })
    }
    var isOn: Binding<Bool> {
        Binding(get: { self.state?.on == 1 }, set: { v in self.set { $0.on = v ? 1 : 0 } })
    }
}

// ponytail: NetService is deprecated but hands us the hostname; NWBrowser needs a throwaway connection to resolve it.
@MainActor @Observable
final class Finder: NSObject, @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {
    var lights: [Light] = []
    @ObservationIgnored private let browser = NetServiceBrowser()
    @ObservationIgnored private var services: [NetService] = []

    override init() {
        super.init()
        browser.delegate = self
        browser.searchForServices(ofType: "_elg._tcp.", inDomain: "local.")
    }
    // Our own preview also switches the camera on, so the call state is frozen while it runs and until it has shut down.
    @ObservationIgnored private var previews = 0
    func previewStarted() { previews += 1 }
    func previewStopped() {
        Task {
            try? await Task.sleep(for: .seconds(3))
            previews = max(0, previews - 1)
        }
    }

    @ObservationIgnored private var beforeCall: [String: LightState] = [:]
    func cameraChanged(active: Bool) async {
        for l in lights {
            await l.refresh()
            if active {
                beforeCall[l.id] = l.state
                l.set { $0 = meeting.state }
            } else if let old = beforeCall.removeValue(forKey: l.id), l.state?.on == 1 { // switched off by hand: leave it off
                l.set { $0 = old }
            }
        }
    }
    // ponytail: polls every 2 s, which also covers plugging the camera in and out; use CMIO listeners if that's too slow.
    func watchCamera() async {
        var was = false
        while true {
            if previews == 0 {
                let now = opalActive() ?? false
                if now != was { await cameraChanged(active: now) }
                was = now
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }
    // Desk monitor plugged in → light on (last brightness/colour); unplugged → off. Only on changes, not at launch.
    // ponytail: matches any display named "LG…"; make it a setting if another LG screen shows up.
    func watchMonitor() {
        func docked() -> Bool { NSScreen.screens.contains { $0.localizedName.hasPrefix("LG") } }
        var was = docked()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let now = docked()
                guard now != was else { return }
                was = now
                for l in self.lights { Task { await l.refresh(); l.set { $0.on = now ? 1 : 0 } } }
            }
        }
    }
    func refresh() { for l in lights { Task { await l.refresh() } } }

    func netServiceBrowser(_ b: NetServiceBrowser, didFind s: NetService, moreComing: Bool) {
        services.append(s)
        s.delegate = self
        s.resolve(withTimeout: 10)
    }
    func netServiceBrowser(_ b: NetServiceBrowser, didRemove s: NetService, moreComing: Bool) {
        services.removeAll { $0 == s }
        lights.removeAll { $0.id == s.name }
    }
    func netServiceDidResolveAddress(_ s: NetService) {
        guard let host = s.hostName?.trimmingCharacters(in: ["."]),
              let url = URL(string: "http://\(host):\(s.port)/elgato/lights") else { return }
        let light = Light(name: s.name, url: url)
        lights.removeAll { $0.id == s.name }
        lights.append(light)
        s.stop()
        Task { await light.refresh() }
    }
}

struct LightView: View {
    let light: Light
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: light.isOn) {
                Text(light.id).font(.headline).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            HStack {
                Image(systemName: "sun.max").frame(width: 18)
                Slider(value: light.bind(\.brightness), in: 3...100).controlSize(.small).accessibilityLabel("Brightness")
                Text("\(light.state?.brightness ?? 0)%").frame(width: 48, alignment: .trailing)
            }
            HStack {
                Image(systemName: "thermometer.medium").frame(width: 18)
                Slider(value: light.bind(\.temperature), in: 143...344).controlSize(.small).accessibilityLabel("Warmth")
                Text(verbatim: "\(light.state.map { Int((1e6 / Double(max($0.temperature, 1)) / 50).rounded()) * 50 } ?? 0)K")
                    .frame(width: 48, alignment: .trailing)
            }
            HStack {
                ForEach(presets, id: \.name) { p in
                    Button { light.set { $0 = p.state } } label: { Text(p.name).frame(maxWidth: .infinity) }
                }
            }
            if !light.reachable { Text("Not responding").font(.caption).foregroundStyle(.secondary) }
        }
        .monospacedDigit()
        .disabled(light.state == nil)
    }
}

// `OpalControl --check`: tries a brightness change and each preset, and a simulated call on the lights found, then restores it.
@MainActor func check(_ finder: Finder) async {
    func wait(_ ok: () -> Bool) async -> Bool {
        for _ in 0..<100 { if ok() { return true }; try? await Task.sleep(for: .milliseconds(100)) }
        return false
    }
    print("Opal:", opalActive().map { $0 ? "active" : "idle" } ?? "not connected")
    guard await wait({ finder.lights.first?.state != nil }), let l = finder.lights.first, let old = l.state
    else { print("FAIL: no light found"); exit(1) }
    let target = old.brightness > 50 ? old.brightness - 10 : old.brightness + 10
    for b in [target - 1, target + 1, target] { l.set { $0.brightness = b } }
    try? await Task.sleep(for: .seconds(1))
    await l.refresh()
    let got = l.state?.brightness
    var presetsOK = true
    for p in presets {
        l.set { $0 = p.state }
        try? await Task.sleep(for: .seconds(1))
        await l.refresh()
        print(p.name, l.state.map { "\($0)" } ?? "nil")
        presetsOK = presetsOK && l.state == p.state
    }
    // Simulated call: start from an off Chill, go to Meeting, come back.
    var off = presets[0].state
    off.on = 0
    l.set { $0 = off }
    var callOK = true
    for (active, want) in [(true, meeting.state), (false, off)] {
        try? await Task.sleep(for: .seconds(1))
        await finder.cameraChanged(active: active)
        try? await Task.sleep(for: .seconds(1))
        await l.refresh()
        print(active ? "Call starts:" : "Call ends:", l.state.map { "\($0)" } ?? "nil")
        callOK = callOK && l.state == want
    }
    // Switched off by hand mid-call: ending the call must not turn it back on.
    l.set { $0 = presets[0].state }
    try? await Task.sleep(for: .seconds(1))
    await finder.cameraChanged(active: true)
    try? await Task.sleep(for: .seconds(1))
    l.set { $0.on = 0 }
    try? await Task.sleep(for: .seconds(1))
    await finder.cameraChanged(active: false)
    try? await Task.sleep(for: .seconds(1))
    await l.refresh()
    print("Off by hand, call ends:", l.state.map { "\($0)" } ?? "nil")
    callOK = callOK && l.state?.on == 0
    l.set { $0 = old }
    try? await Task.sleep(for: .seconds(1))
    await l.refresh()
    let pass = presetsOK && callOK && got == target && l.state == old && l.reachable
    print("\(pass ? "PASS" : "FAIL"): \(l.id) wanted \(target), got \(got ?? -1), restored \(l.state == old)")
    exit(pass ? 0 : 1)
}
