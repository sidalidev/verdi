import AppKit
import CoreAudio
import Observation
import ServiceManagement
import SwiftUI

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

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

    private(set) var on = false
    private(set) var outputName = ""
    private(set) var problem: String?
    var launchAtLogin = SMAppService.mainApp.status == .enabled

    @ObservationIgnored private let retuner = Retuner()
    @ObservationIgnored private let onKey = "on"

    private init() {
        watchOutput()
        if let seconds = Self.argument("--seconds").flatMap(Double.init), let path = Self.argument("--record") {
            selfTest(seconds: seconds, url: URL(fileURLWithPath: path))
        } else if UserDefaults.standard.object(forKey: onKey) == nil || UserDefaults.standard.bool(forKey: onKey) {
            setOn(true)
        }
    }

    func setOn(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: onKey)
        if value { start() } else { retuner.stop(); on = false; problem = nil }
    }

    func setLaunchAtLogin(_ value: Bool) {
        do {
            if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = "Could not change the login item: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func start(recordingTo url: URL? = nil) {
        do {
            try retuner.start(recordingTo: url)
            on = true
            problem = nil
            outputName = retuner.outputName
        } catch {
            on = false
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
        start(recordingTo: url)
        print(on ? "Retuning to \(outputName) for \(seconds) s" : "Failed: \(problem ?? "?")")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            self.retuner.stop()
            exit(self.problem == nil ? 0 : 1)
        }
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
                    Text(model.on ? "Your Mac plays in 432 Hz" : "Standard tuning, 440 Hz")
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

            Divider()

            Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                .toggleStyle(.checkbox)
                .font(.system(size: 13))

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
        .frame(width: 280)
    }
}

extension Color {
    /// Vert-de-gris, Verdi's color.
    static let accent = Color(red: 0x3E / 255, green: 0x8E / 255, blue: 0x7E / 255)
}
