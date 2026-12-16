import Foundation

struct HomebrewInstallationDetector {
    private static let defaultCaskroomCandidatePaths = [
        "/opt/homebrew/Caskroom/voicepi",
        "/usr/local/Caskroom/voicepi"
    ]

    private let fileManager: FileManager
    private let caskroomCandidatePaths: [String]

    init(
        fileManager: FileManager = .default,
        caskroomCandidatePaths: [String]? = nil
    ) {
        self.fileManager = fileManager
        if let caskroomCandidatePaths {
            self.caskroomCandidatePaths = caskroomCandidatePaths
        } else {
            var paths = Self.defaultCaskroomCandidatePaths
            if let customCaskroom = ProcessInfo.processInfo.environment["HOMEBREW_CASKROOM"],
               !customCaskroom.isEmpty {
                paths.insert(
                    URL(fileURLWithPath: customCaskroom, isDirectory: true)
                        .appendingPathComponent("voicepi", isDirectory: true)
                        .path,
                    at: 0
                )
            }
            self.caskroomCandidatePaths = paths
        }
    }

    func detectInstallationSource(bundleURL: URL = Bundle.main.bundleURL) async -> AppInstallationSource {
        let resolvedBundlePath = bundleURL.resolvingSymlinksInPath().path.lowercased()
        if resolvedBundlePath.contains("/caskroom/voicepi/") {
            return .homebrewManaged
        }

        // Fast-path filesystem check avoids spawning Ruby `brew` (0.5-2.5s) at app launch.
        for candidatePath in caskroomCandidatePaths {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: candidatePath, isDirectory: &isDirectory),
               isDirectory.boolValue {
                return .homebrewManaged
            }
        }

        return .directDownload
    }
}
