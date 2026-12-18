import SwiftUI
import AppKit

final class MonitorVM: ObservableObject {
    @Published var luminance: Double = 60
    @Published var contrast: Double = 70
    @Published var temperature: Double = 6500 // 2700K (Warm) to 6500K (Daylight)
    @Published var red: Double = 50
    @Published var green: Double = 50
    @Published var blue: Double = 50
    @Published var volume: Double = 50
    @Published var status: String = "Ready"

    private let m1ddc = "/opt/homebrew/bin/m1ddc"
    private var timers: [String: Timer] = [:]

    init() {
        refresh()
    }

    @discardableResult
    func run(_ launchPath: String, _ args: [String]) -> String {
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: launchPath)
        task.arguments = args
        task.standardOutput = pipe
        task.standardError = pipe
        do {
            try task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        } catch {
            return error.localizedDescription
        }
    }

    func refresh() {
        DispatchQueue.global(qos: .userInitiated).async {
            let l = Double(self.run(self.m1ddc, ["get", "luminance"])) ?? self.luminance
            let c = Double(self.run(self.m1ddc, ["get", "contrast"])) ?? self.contrast
            let r = Double(self.run(self.m1ddc, ["get", "red"])) ?? self.red
            let g = Double(self.run(self.m1ddc, ["get", "green"])) ?? self.green
            let b = Double(self.run(self.m1ddc, ["get", "blue"])) ?? self.blue
            let v = Double(self.run(self.m1ddc, ["get", "volume"])) ?? self.volume
            DispatchQueue.main.async {
                self.luminance = l
                self.contrast = c
                self.red = r
                self.green = g
                self.blue = b
                self.volume = v
                self.status = "Synced with LG"
            }
        }
    }

    func setDebounced(_ control: String, value: Double) {
        let intVal = Int(value.rounded())
        timers[control]?.invalidate()
        timers[control] = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { _ in
            DispatchQueue.global(qos: .userInitiated).async {
                _ = self.run(self.m1ddc, ["set", control, "\(intVal)"])
                DispatchQueue.main.async {
                    self.status = "Set \(control) → \(intVal)"
                }
            }
        }
    }

    func setRaw(_ control: String, _ value: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            _ = self.run(self.m1ddc, ["set", control, value])
            DispatchQueue.main.async {
                self.status = "Set \(control) → \(value)"
            }
        }
    }

    func setTemperature(_ kelvin: Double) {
        // Normalize: 1.0 at 6500K (daylight), 0.0 at 2700K (warm night)
        let t = max(0, min(1, (kelvin - 2700.0) / (6500.0 - 2700.0)))
        // Aggressive curve mapped to LG RGB gain (0-50 baseline)
        let r = 50.0 + ((1.0 - t) * 10.0)     // 50 -> 60 as it gets warmer
        let g = 34.0 + (t * 16.0)             // 50 -> 34 as it gets warmer
        let b = 12.0 + (t * 38.0)             // 50 -> 12 as it gets warmer

        red = r; green = g; blue = b
        timers["temp"]?.invalidate()
        timers["temp"] = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { _ in
            DispatchQueue.global(qos: .userInitiated).async {
                _ = self.run(self.m1ddc, ["set", "red", "\(Int(r))"])
                _ = self.run(self.m1ddc, ["set", "green", "\(Int(g))"])
                _ = self.run(self.m1ddc, ["set", "blue", "\(Int(b))"])
                DispatchQueue.main.async {
                    self.status = "Temp → \(Int(kelvin))K"
                }
            }
        }
    }

    func applyPreset(name: String, l: Double, c: Double, temp: Double) {
        luminance = l; contrast = c; temperature = temp
        status = "Applying \(name)..."
        DispatchQueue.global(qos: .userInitiated).async {
            _ = self.run(self.m1ddc, ["set", "luminance", "\(Int(l))"])
            _ = self.run(self.m1ddc, ["set", "contrast", "\(Int(c))"])
            DispatchQueue.main.async {
                self.setTemperature(temp)
                self.status = "Preset: \(name)"
            }
        }
    }
}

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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("LG UltraGear")
                    .font(.headline)
                Spacer()
                Button("Sync") { vm.refresh() }
                    .buttonStyle(.borderless)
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
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.borderless)
                    .font(.caption2)
            }
        }
        .padding(14)
        .frame(width: 315)
    }
}

@main
struct MonitorBarApp: App {
    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
    }
    var body: some Scene {
        MenuBarExtra("LG", systemImage: "display") {
            ContentView()
        }
        .menuBarExtraStyle(.window)
    }
}
