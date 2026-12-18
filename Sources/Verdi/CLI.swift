import Foundation
import VerdiCore

/// Command line, used by the release script:
///   Verdi --verify-update ZIP SIG
///   Verdi --check-update ZIP SIG VERSION
///   Verdi --version
enum CLI {
    /// nil: not a command, start the app.
    static func run(_ arguments: [String]) -> Int32? {
        let args = Array(arguments.dropFirst())
        switch args.first {
        case "--version":
            print(Model.version)
            return 0
        case "--verify-update":
            guard args.count == 3, let zip = try? Data(contentsOf: URL(fileURLWithPath: args[1])),
                  let sig = try? String(contentsOfFile: args[2], encoding: .utf8) else { return usage() }
            let ok = UpdateCheck.verifySignature(of: zip, signatureBase64: sig)
            print(ok ? "valid" : "invalid")
            return ok ? 0 : 1
        case "--check-update":
            guard args.count == 4, let sig = try? String(contentsOfFile: args[2], encoding: .utf8) else { return usage() }
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("verdi-check-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: work) }
            do {
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                let app = try UpdateCheck.checkDownloaded(zip: URL(fileURLWithPath: args[1]), signature: sig,
                                                          expectedVersion: args[3], workFolder: work)
                print("ok: \(app.lastPathComponent) \(args[3])")
                return 0
            } catch {
                print("refused: \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
                return 1
            }
        case "--help":
            return usage()
        default:
            return nil
        }
    }

    private static func usage() -> Int32 {
        print("""
        Verdi --verify-update ZIP SIG
        Verdi --check-update ZIP SIG VERSION
        Verdi --version
        Verdi --record OUT.caf --seconds N   (self-test: retune N seconds and keep the result)
        """)
        return 2
    }
}
