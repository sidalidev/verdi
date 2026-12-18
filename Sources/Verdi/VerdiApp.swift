import AppKit
import CoreAudio
import Observation
import ServiceManagement
import SwiftUI
import VerdiCore

@main
struct VerdiApp: App {
    @State private var model = Model.shared

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model)
        } label: {
            Image(systemName: model.on ? "tuningfork" : "speaker.wave.2")
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
@Observable
final class Model {
    static let shared = Model()

    nonisolated static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

    private(set) var on = false
    private(set) var outputName = ""
    private(set) var problem: String?
    /// A short message from the updater, shown in the menu until the next one.
    var notice: String?
    var launchAtLogin = SMAppService.mainApp.status == .enabled

    // The meter, refreshed only while the menu is open.
    private(set) var bars = [Float](repeating: 0, count: Analyzer.bands)
    private(set) var pitchBefore: Double?
    private(set) var pitchAfter: Double?
    @ObservationIgnored private var meterTimer: Timer?
    @ObservationIgnored private let analyzerBefore = Analyzer()
    @ObservationIgnored private let analyzerAfter = Analyzer()
    @ObservationIgnored private var pitchTick = 0

    @ObservationIgnored private let retuner = Retuner()
    @ObservationIgnored private let onKey = "on"

    private init() {
        if let code = CLI.run(CommandLine.arguments) { exit(code) }
        if let path = Self.argument("--panel-image") { renderPanel(to: path) }
        watchOutput()
        Updater.shared.start()
        if let seconds = Self.argument("--seconds").flatMap(Double.init), let path = Self.argument("--record") {
            selfTest(seconds: seconds, url: URL(fileURLWithPath: path))
        } else if UserDefaults.standard.object(forKey: onKey) == nil || UserDefaults.standard.bool(forKey: onKey) {
            setOn(true)
        }
    }

    func setOn(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: onKey)
        if value {
            start()
        } else {
            on = false
            problem = nil
            let retuner = self.retuner
            audio.async { retuner.stop() }
        }
    }

    func setLaunchAtLogin(_ value: Bool) {
        do {
            if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = "Could not change the login item: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func meter(_ visible: Bool) {
        meterTimer?.invalidate()
        meterTimer = nil
        guard visible else { return }
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in
            MainActor.assumeIsolated { Model.shared.readMeter() }
        }
    }

    private func readMeter() {
        guard on, let scopes = retuner.scopes else {
            bars = bars.map { $0 * 0.8 }
            pitchBefore = nil; pitchAfter = nil
            return
        }
        let after = analyzerAfter.read(scopes.after, sampleRate: retuner.sampleRate)
        // Bars fall smoothly, rise at once.
        bars = zip(bars, after.bars).map { max($1, $0 * 0.85) }
        // The pitch readout changes a few times a second, to stay readable.
        pitchTick += 1
        if pitchTick % 6 == 0 {
            let before = analyzerBefore.read(scopes.before, sampleRate: retuner.sampleRate)
            pitchBefore = before.pitch
            pitchAfter = after.pitch
        }
    }

    /// Core Audio calls can wait on macOS (the permission prompt, a device waking up): they run
    /// on their own queue so the menu bar icon is never held up.
    @ObservationIgnored private let audio = DispatchQueue(label: "dev.sidali.verdi.control")

    private func start() {
        on = true
        problem = nil
        let retuner = self.retuner
        audio.async {
            var failure: String?
            do { try retuner.start() } catch { failure = error.localizedDescription }
            let name = retuner.outputName
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let model = Model.shared
                    guard UserDefaults.standard.bool(forKey: model.onKey) else { return }
                    model.on = failure == nil
                    model.problem = failure
                    model.outputName = name
                }
            }
        }
    }

    /// The self-test runs in the foreground, it has nothing else to do.
    private func startNow(recordingTo url: URL) {
        do {
            try retuner.start(recordingTo: url)
            on = true
            outputName = retuner.outputName
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Headphones plugged in, AirPods connected, display chosen: follow the new output.
    private func watchOutput() {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in
            MainActor.assumeIsolated {
                let model = Model.shared
                if model.on {
                    // Give the new device a moment to settle.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.start() }
                }
            }
        }
    }

    /// `Verdi --record out.caf --seconds 5`: retune for a few seconds, keep the result, quit.
    private func selfTest(seconds: Double, url: URL) {
        startNow(recordingTo: url)
        print(on ? "Retuning to \(outputName) for \(seconds) s" : "Failed: \(problem ?? "?")")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            if let scopes = self.retuner.scopes {
                let b = self.analyzerBefore.read(scopes.before, sampleRate: self.retuner.sampleRate)
                let a = self.analyzerAfter.read(scopes.after, sampleRate: self.retuner.sampleRate)
                print("Meter: apps play \(MenuView.hz(b.pitch)), you hear \(MenuView.hz(a.pitch)), loudest bar \(a.bars.max() ?? 0)")
            }
            self.retuner.stop()
            exit(self.problem == nil ? 0 : 1)
        }
    }

    /// `Verdi --panel-image out.png`: the menu as it looks while music plays, for the README.
    private func renderPanel(to path: String) {
        on = true
        outputName = "AirPods Pro"
        pitchBefore = 440.0
        pitchAfter = 432.0
        bars = (0..<Analyzer.bands).map { i in
            let x = Float(i) / Float(Analyzer.bands)
            return max(0.08, min(1, 0.95 - x * 0.8 + 0.12 * sin(Float(i) * 1.7)))
        }
        let view = MenuView(model: self).background(Color(nsColor: .windowBackgroundColor))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { exit(1) }
        try? png.write(to: URL(fileURLWithPath: path))
        exit(0)
    }

    private static func argument(_ name: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
}

struct MenuView: View {
    @Bindable var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accent)
                        .frame(width: 36, height: 36)
                    Image(systemName: "tuningfork")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Verdi").font(.system(size: 15, weight: .semibold))
                    Text(model.on ? "Playing in 432 Hz" : "Off, standard 440 Hz")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { model.on }, set: { model.setOn($0) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .tint(.accent)
            }

            if let problem = model.problem {
                Text(problem)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if model.on {
                Label(model.outputName, systemImage: "hifispeaker")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            if model.on {
                MeterView(bars: model.bars)
                    .frame(height: 64)
                HStack(spacing: 6) {
                    Text("Apps play")
                    Text(Self.hz(model.pitchBefore)).monospacedDigit().foregroundStyle(.primary)
                    Image(systemName: "arrow.right")
                    Text("you hear")
                    Text(Self.hz(model.pitchAfter)).monospacedDigit().foregroundStyle(Color.accent).fontWeight(.semibold)
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }

            Divider()

            Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                .toggleStyle(.checkbox)
                .font(.system(size: 13))

            switch Updater.shared.state {
            case .ready(let v):
                Button("Restart to use Verdi \(v)") { Updater.shared.restart() }
                    .buttonStyle(.borderedProminent)
                    .tint(.accent)
            case .checking, .downloading:
                Text("Checking for updates…").font(.system(size: 12)).foregroundStyle(.secondary)
            case .idle:
                if let notice = model.notice {
                    Text(notice).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack {
                Button("Check for updates") { Updater.shared.check(manual: true) }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12))
                Spacer()
            }

            HStack {
                Text("Version \(Model.version)")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12))
            }
        }
        .padding(16)
        .frame(width: 300)
        .onAppear { model.meter(true) }
        .onDisappear { model.meter(false) }
    }

    static func hz(_ value: Double?) -> String {
        guard let value else { return "--" }
        return String(format: "%.1f Hz", value)
    }
}

/// Bars that move with the sound coming out of the Mac.
struct MeterView: View {
    let bars: [Float]

    var body: some View {
        Canvas { context, size in
            let gap: CGFloat = 3
            let width = (size.width - gap * CGFloat(bars.count - 1)) / CGFloat(bars.count)
            for (i, value) in bars.enumerated() {
                let h = max(3, size.height * CGFloat(value))
                let rect = CGRect(x: CGFloat(i) * (width + gap), y: size.height - h, width: width, height: h)
                context.fill(Path(roundedRect: rect, cornerRadius: min(width / 2, 3)),
                             with: .color(Color.accent.opacity(0.35 + 0.65 * Double(value))))
            }
        }
        .accessibilityLabel("Sound level")
    }
}

extension Color {
    /// Vert-de-gris, Verdi's color.
    static let accent = Color(red: 0x3E / 255, green: 0x8E / 255, blue: 0x7E / 255)
}
