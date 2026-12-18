import SwiftUI
import AppKit
import ServiceManagement

struct DisplayInfo: Identifiable, Hashable {
    let id: String
    let name: String
}

final class MonitorVM: ObservableObject {
    @Published var luminance: Double = 60
    @Published var contrast: Double = 70
    @Published var temperature: Double = 6500 // 2700K (Warm) to 6500K (Daylight)
    @Published var red: Double = 50
    @Published var green: Double = 50
    @Published var blue: Double = 50
    @Published var volume: Double = 50
    @Published var status: String = "Ready"

    @Published var displays: [DisplayInfo] = []
    @Published var selectedDisplayId: String? = nil

    private let m1ddc = "/opt/homebrew/bin/m1ddc"
    private var timers: [String: Task<Void, Never>] = [:]

    init() {
        loadSettings()
        Task {
            await detectDisplays()
            await refresh()
        }
    }

    // MARK: - DDC execution (async + retry)

    private func runAsync(_ args: [String]) async -> String {
        let m1ddc = self.m1ddc
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let task = Process()
                let pipe = Pipe()
                task.executableURL = URL(fileURLWithPath: m1ddc)
                task.arguments = args
                task.standardOutput = pipe
                task.standardError = pipe
                do {
                    try task.run()
                    task.waitUntilExit()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    let result = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(returning: error.localizedDescription)
                }
            }
        }
    }

    func runM1ddc(_ args: [String], maxRetries: Int = 2) async -> String {
        var lastResult = ""
        for attempt in 1...maxRetries {
            let result = await runAsync(args)
            let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty,
               !trimmed.lowercased().contains("failure"),
               !trimmed.lowercased().contains("no valid"),
               !trimmed.lowercased().contains("unsupported"),
               !trimmed.lowercased().contains("invalid command") {
                return trimmed
            }
            lastResult = trimmed
            if attempt < maxRetries {
                try? await Task.sleep(nanoseconds: UInt64(attempt) * 250_000_000) // 250ms, 500ms
            }
        }
        return lastResult
    }

    // MARK: - Settings persistence

    func loadSettings() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            "luminance": 60.0,
            "contrast": 70.0,
            "temperature": 6500.0,
            "red": 50.0,
            "green": 50.0,
            "blue": 50.0,
            "volume": 50.0,
        ])
        luminance = defaults.double(forKey: "luminance")
        contrast = defaults.double(forKey: "contrast")
        temperature = defaults.double(forKey: "temperature")
        red = defaults.double(forKey: "red")
        green = defaults.double(forKey: "green")
        blue = defaults.double(forKey: "blue")
        volume = defaults.double(forKey: "volume")
    }

    func saveSettings() {
        let defaults = UserDefaults.standard
        defaults.set(luminance, forKey: "luminance")
        defaults.set(contrast, forKey: "contrast")
        defaults.set(temperature, forKey: "temperature")
        defaults.set(red, forKey: "red")
        defaults.set(green, forKey: "green")
        defaults.set(blue, forKey: "blue")
        defaults.set(volume, forKey: "volume")
    }

    // MARK: - Display detection

    func detectDisplays() async {
        let output = await runAsync(["display", "list"])
        var found: [DisplayInfo] = []
        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.starts(with: "[") else { continue }
            // Parse "[1] LG ULTRAGEAR (UUID)"
            if let bracketEnd = trimmed.firstIndex(of: "]") {
                let afterBracket = trimmed.index(after: bracketEnd)
                let rest = String(trimmed[afterBracket...]).trimmingCharacters(in: .whitespaces)
                let name: String
                if let parenStart = rest.firstIndex(of: "(") {
                    name = String(rest[..<parenStart]).trimmingCharacters(in: .whitespaces)
                } else {
                    name = rest
                }

                // Filter out built-in display: "Unknown Display", empty, "(null)", or UUID starting with "37D8832A-"
                let lowerName = name.lowercased()
                let isBuiltIn = lowerName == "unknown display" || lowerName == "(null)" || name.isEmpty || trimmed.contains("37D8832A-")
                if !isBuiltIn {
                    found.append(DisplayInfo(id: trimmed, name: name.isEmpty ? trimmed : name))
                }
            } else {
                found.append(DisplayInfo(id: trimmed, name: trimmed))
            }
        }
        let finalFound = found
        await MainActor.run {
            self.displays = finalFound
            if self.selectedDisplayId == nil, let first = finalFound.first {
                self.selectedDisplayId = first.id
            }
        }
    }

    func displayArgs() -> [String] {
        guard let id = selectedDisplayId else { return [] }
        let scanner = Scanner(string: id)
        var num: Int = 0
        if scanner.scanInt(&num) {
            return ["display", "\(num)"]
        }
        return []
    }

    // MARK: - Controls

    func refresh() async {
        let dArgs = displayArgs()
        async let l = runM1ddc(dArgs + ["get", "luminance"])
        async let c = runM1ddc(dArgs + ["get", "contrast"])
        async let r = runM1ddc(dArgs + ["get", "red"])
        async let g = runM1ddc(dArgs + ["get", "green"])
        async let b = runM1ddc(dArgs + ["get", "blue"])
        async let v = runM1ddc(dArgs + ["get", "volume"])

        let results = await (l, c, r, g, b, v)

        await MainActor.run {
            if let val = Double(results.0), !results.0.isEmpty { self.luminance = val }
            if let val = Double(results.1), !results.1.isEmpty { self.contrast = val }
            if let val = Double(results.2), !results.2.isEmpty { self.red = val }
            if let val = Double(results.3), !results.3.isEmpty { self.green = val }
            if let val = Double(results.4), !results.4.isEmpty { self.blue = val }
            if let val = Double(results.5), !results.5.isEmpty { self.volume = val }
            self.status = "Synced"
        }
    }

    func setDebounced(_ control: String, value: Double) {
        let intVal = Int(value.rounded())
        timers[control]?.cancel()
        timers[control] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000) // 120ms debounce
            guard Task.isCancelled == false, let self = self else { return }
            let dArgs = self.displayArgs()
            _ = await self.runM1ddc(dArgs + ["set", control, "\(intVal)"])
            await MainActor.run {
                self.status = "Set \(control) → \(intVal)"
                self.saveSettings()
            }
        }
    }

    func setRaw(_ control: String, _ value: String) {
        Task { [weak self] in
            guard let self = self else { return }
            let dArgs = self.displayArgs()
            _ = await self.runM1ddc(dArgs + ["set", control, value])
            await MainActor.run {
                self.status = "Set \(control) → \(value)"
            }
        }
    }

    func setTemperature(_ kelvin: Double) {
        let t = max(0, min(1, (kelvin - 2700.0) / (6500.0 - 2700.0)))
        let r = 50.0 + ((1.0 - t) * 10.0)
        let g = 34.0 + (t * 16.0)
        let b = 12.0 + (t * 38.0)

        red = r; green = g; blue = b
        timers["temp"]?.cancel()
        timers["temp"] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard Task.isCancelled == false, let self = self else { return }
            let dArgs = self.displayArgs()
            async let _ = self.runM1ddc(dArgs + ["set", "red", "\(Int(r))"])
            async let _ = self.runM1ddc(dArgs + ["set", "green", "\(Int(g))"])
            async let _ = self.runM1ddc(dArgs + ["set", "blue", "\(Int(b))"])
            await MainActor.run {
                self.status = "Temp → \(Int(kelvin))K"
                self.saveSettings()
            }
        }
    }

    func applyPreset(name: String, l: Double, c: Double, temp: Double) {
        luminance = l; contrast = c; temperature = temp
        status = "Applying \(name)..."
        Task { [weak self] in
            guard let self = self else { return }
            let dArgs = self.displayArgs()
            async let _ = self.runM1ddc(dArgs + ["set", "luminance", "\(Int(l))"])
            async let _ = self.runM1ddc(dArgs + ["set", "contrast", "\(Int(c))"])
            self.setTemperature(temp)
            await MainActor.run {
                self.status = "Preset: \(name)"
                self.saveSettings()
            }
        }
    }

    // MARK: - Launch at Login

    var isLaunchAtLoginEnabled: Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        }
        return false
    }

    func toggleLaunchAtLogin() {
        guard #available(macOS 13.0, *) else { return }
        do {
            if isLaunchAtLoginEnabled {
                try SMAppService.mainApp.unregister()
                status = "Launch at Login: Off"
            } else {
                try SMAppService.mainApp.register()
                status = "Launch at Login: On"
            }
        } catch {
            status = "Launch at Login error: \(error.localizedDescription)"
        }
    }
}

// MARK: - Views

struct SliderRow: View {
    let label: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...100
    var step: Double = 1
    var suffix: String = ""
    let onChange: (Double) -> Void

    var body: some View {
        HStack {
            Text(label)
                .font(.caption)
                .frame(width: 68, alignment: .leading)
            Slider(value: $value, in: range, step: step)
                .onChange(of: value) { _, newValue in
                    onChange(newValue)
                }
            Text("\(Int(value))\(suffix)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
    }
}

struct ContentView: View {
    @StateObject private var vm = MonitorVM()

    private var selectedDisplay: DisplayInfo? {
        guard let id = vm.selectedDisplayId else { return nil }
        return vm.displays.first { $0.id == id }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(selectedDisplay?.name ?? "No Display")
                    .font(.headline)
                Spacer()
                Button("Sync") { Task { await vm.refresh() } }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }

            if vm.displays.count > 1 {
                Picker("Display", selection: Binding(
                    get: { vm.selectedDisplayId ?? "" },
                    set: { newValue in
                        if let d = vm.displays.first(where: { $0.id == newValue }) {
                            vm.selectedDisplayId = d.id
                        }
                    }
                )) {
                    ForEach(vm.displays) { display in
                        Text(display.name).tag(display.id)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 140)
                .font(.caption)
            }

            Divider()

            Text("Presets").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Button("Work")   { vm.applyPreset(name: "Work",   l: 70, c: 70, temp: 6500) }
                    Button("Night")  { vm.applyPreset(name: "Night",  l: 25, c: 55, temp: 3000) }
                    Button("FPS")    { vm.applyPreset(name: "FPS",    l: 95, c: 80, temp: 6500) }
                    Button("Movie")  { vm.applyPreset(name: "Movie",  l: 85, c: 75, temp: 5000) }
                }
                HStack(spacing: 6) {
                    Button("OLED")       { vm.applyPreset(name: "OLED",       l: 15, c: 85, temp: 6500) }
                    Button("OLED Dark")  { vm.applyPreset(name: "OLED Dark",  l: 5,  c: 90, temp: 5500) }
                    Button("OLED Game")  { vm.applyPreset(name: "OLED Game",  l: 40, c: 100, temp: 6500) }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Divider()

            SliderRow(label: "Brightness", value: $vm.luminance) { vm.setDebounced("luminance", value: $0) }
            SliderRow(label: "Contrast", value: $vm.contrast) { vm.setDebounced("contrast", value: $0) }
            SliderRow(label: "Temp", value: $vm.temperature, range: 2700...6500, step: 100, suffix: "K") { vm.setTemperature($0) }
            SliderRow(label: "Red", value: $vm.red) { vm.setDebounced("red", value: $0) }
            SliderRow(label: "Green", value: $vm.green) { vm.setDebounced("green", value: $0) }
            SliderRow(label: "Blue", value: $vm.blue) { vm.setDebounced("blue", value: $0) }
            SliderRow(label: "Volume", value: $vm.volume) { vm.setDebounced("volume", value: $0) }

            Divider()

            HStack(spacing: 6) {
                Button("HDMI 1") { vm.setRaw("input-alt", "144") }
                Button("HDMI 2") { vm.setRaw("input-alt", "145") }
                Button("DP 1") { vm.setRaw("input-alt", "208") }
                Button("Mute") { vm.setRaw("mute", "on") }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            HStack {
                Text(vm.status)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Toggle("Launch at Login", isOn: Binding(
                    get: { vm.isLaunchAtLoginEnabled },
                    set: { _ in vm.toggleLaunchAtLogin() }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .help(vm.isLaunchAtLoginEnabled ? "Disable launch at login" : "Enable launch at login")
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.borderless)
                    .font(.caption2)
            }
        }
        .padding(14)
        .frame(width: 330)
    }
}

@main
struct MonitorBarApp: App {
    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
    }
    var body: some Scene {
        MenuBarExtra("DisplayBar", systemImage: "display") {
            ContentView()
        }
        .menuBarExtraStyle(.window)
    }
}
