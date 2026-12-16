import Foundation
import UIKit
import XCTest
@testable import VoicePiApp

final class VoicePiThemeContractTests: XCTestCase {

    // MARK: - Token Resolution (Sunny Light & Moonlight Dark)

    func testAllTokenSpecsResolveCleanlyInLightAndDarkTraits() {
        XCTAssertFalse(VoicePiTheme.allTokenSpecs.isEmpty, "VoicePiTheme.allTokenSpecs must not be empty")
        XCTAssertEqual(VoicePiTheme.allTokenSpecs.count, 20, "Expected all 20 Sunny/Moonlight semantic tokens")

        let uniqueNames = Set(VoicePiTheme.allTokenSpecs.map(\.name))
        XCTAssertEqual(uniqueNames.count, VoicePiTheme.allTokenSpecs.count, "Token names must be unique")

        let uniqueCSSNames = Set(VoicePiTheme.allTokenSpecs.map(\.cssName))
        XCTAssertEqual(uniqueCSSNames.count, VoicePiTheme.allTokenSpecs.count, "CSS token names must be unique")

        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        let tolerance = 0.005

        for spec in VoicePiTheme.allTokenSpecs {
            let resolvedLightUI = spec.uiColor.resolvedColor(with: lightTraits)
            let resolvedDarkUI = spec.uiColor.resolvedColor(with: darkTraits)

            guard let lightRGBA = VoicePiTheme.RGBA(uiColor: resolvedLightUI) else {
                XCTFail("Failed to extract RGBA in Sunny (Light) mode for token '\(spec.name)'")
                continue
            }
            guard let darkRGBA = VoicePiTheme.RGBA(uiColor: resolvedDarkUI) else {
                XCTFail("Failed to extract RGBA in Moonlight (Dark) mode for token '\(spec.name)'")
                continue
            }

            XCTAssertEqual(lightRGBA.red, spec.light.red, accuracy: tolerance, "Light red mismatch for \(spec.name)")
            XCTAssertEqual(lightRGBA.green, spec.light.green, accuracy: tolerance, "Light green mismatch for \(spec.name)")
            XCTAssertEqual(lightRGBA.blue, spec.light.blue, accuracy: tolerance, "Light blue mismatch for \(spec.name)")
            XCTAssertEqual(lightRGBA.alpha, spec.light.alpha, accuracy: tolerance, "Light alpha mismatch for \(spec.name)")

            XCTAssertEqual(darkRGBA.red, spec.dark.red, accuracy: tolerance, "Dark red mismatch for \(spec.name)")
            XCTAssertEqual(darkRGBA.green, spec.dark.green, accuracy: tolerance, "Dark green mismatch for \(spec.name)")
            XCTAssertEqual(darkRGBA.blue, spec.dark.blue, accuracy: tolerance, "Dark blue mismatch for \(spec.name)")
            XCTAssertEqual(darkRGBA.alpha, spec.dark.alpha, accuracy: tolerance, "Dark alpha mismatch for \(spec.name)")

            // Also confirm helper resolution matches trait collection lookup.
            XCTAssertEqual(spec.resolvedRGBA(for: .light), lightRGBA, "resolvedRGBA(.light) mismatch for \(spec.name)")
            XCTAssertEqual(spec.resolvedRGBA(for: .dark), darkRGBA, "resolvedRGBA(.dark) mismatch for \(spec.name)")

            // Sunny and Moonlight palettes must intentionally diverge for every semantic token.
            XCTAssertNotEqual(
                lightRGBA,
                darkRGBA,
                "Token '\(spec.name)' resolved identically in Light and Dark modes"
            )
        }
    }

    // MARK: - WCAG AA Contrast Audit (≥ 4.5:1 Light & Dark)

    func testAllContrastAuditPairsMeetWCAGAAInLightAndDark() {
        XCTAssertFalse(VoicePiTheme.contrastAuditPairs.isEmpty, "VoicePiTheme.contrastAuditPairs must not be empty")

        for pair in VoicePiTheme.contrastAuditPairs {
            let minimum = max(4.5, pair.minimumRatio)

            let lightRatio = pair.lightContrastRatio
            let darkRatio = pair.darkContrastRatio

            XCTAssertTrue(
                pair.passesLight,
                "Pair \(pair.id) failed Light WCAG check (ratio: \(String(format: "%.2f", lightRatio)), min: \(minimum))"
            )
            XCTAssertGreaterThanOrEqual(
                lightRatio,
                minimum,
                "Pair \(pair.id) Light contrast \(String(format: "%.2f", lightRatio)):1 < \(minimum):1"
            )

            XCTAssertTrue(
                pair.passesDark,
                "Pair \(pair.id) failed Dark WCAG check (ratio: \(String(format: "%.2f", darkRatio)), min: \(minimum))"
            )
            XCTAssertGreaterThanOrEqual(
                darkRatio,
                minimum,
                "Pair \(pair.id) Dark contrast \(String(format: "%.2f", darkRatio)):1 < \(minimum):1"
            )

            // Verify live trait-resolved UIColors also satisfy the same WCAG AA bar.
            let resolvedLightRatio = pair.foreground
                .resolvedRGBA(for: .light)
                .contrastRatio(against: pair.background.resolvedRGBA(for: .light))
            let resolvedDarkRatio = pair.foreground
                .resolvedRGBA(for: .dark)
                .contrastRatio(against: pair.background.resolvedRGBA(for: .dark))

            XCTAssertGreaterThanOrEqual(
                resolvedLightRatio,
                minimum,
                "Resolved Light contrast for \(pair.id) fell below \(minimum):1"
            )
            XCTAssertGreaterThanOrEqual(
                resolvedDarkRatio,
                minimum,
                "Resolved Dark contrast for \(pair.id) fell below \(minimum):1"
            )
        }
    }

    // MARK: - Layout Guardrails

    func testLayoutMetricsHonorNativeIOSGeometryAndTouchTargets() {
        XCTAssertGreaterThanOrEqual(VoicePiTheme.Layout.touchMin, 44)
        XCTAssertEqual(VoicePiTheme.Layout.pageMargin, 20)
        XCTAssertEqual(VoicePiTheme.Layout.sectionGap, 20)
        XCTAssertGreaterThanOrEqual(VoicePiTheme.Layout.rowMinHeight, 60)
        XCTAssertEqual(VoicePiTheme.Layout.primaryButtonHeight, 50)
        XCTAssertEqual(VoicePiTheme.Layout.keyboardTopBarHeight, 48)
        XCTAssertEqual(VoicePiTheme.Layout.keyboardKeyHeight, 46)
        XCTAssertEqual(VoicePiTheme.Layout.keyboardRowSpacing, 10)
        XCTAssertEqual(VoicePiTheme.Layout.floatingTabBarHeight, 62)
    }

    // MARK: - Static Source Guard (Zero Raw Color Literals Outside VoicePiTheme.swift)

    func testNoRawColorLiteralsOutsideVoicePiTheme() throws {
        // Resolve ios/VoicePiKeyboard root relative to this test file:
        // <repo>/ios/VoicePiKeyboard/VoicePiAppTests/VoicePiThemeContractTests.swift
        let thisFileURL = URL(fileURLWithPath: #filePath)
        let projectRoot = thisFileURL
            .deletingLastPathComponent() // VoicePiAppTests
            .deletingLastPathComponent() // ios/VoicePiKeyboard

        let fileManager = FileManager.default
        let directoriesToScan = [
            projectRoot.appendingPathComponent("VoicePiApp/Sources", isDirectory: true),
            projectRoot.appendingPathComponent("VoicePiKeyboardExtension/Sources", isDirectory: true),
            projectRoot.appendingPathComponent("VoicePiLiveActivityExtension/Sources", isDirectory: true),
        ]
        let sharedComponentsURL = projectRoot
            .appendingPathComponent("SharedUI/VoicePiSharedComponents.swift", isDirectory: false)

        var filesToScan: [URL] = []

        for directory in directoriesToScan {
            XCTAssertTrue(
                fileManager.fileExists(atPath: directory.path),
                "Expected source directory missing at \(directory.path)"
            )
            let enumerator = fileManager.enumerator(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
            while let url = enumerator?.nextObject() as? URL {
                if url.pathExtension == "swift" {
                    filesToScan.append(url)
                }
            }
        }

        XCTAssertTrue(
            fileManager.fileExists(atPath: sharedComponentsURL.path),
            "Expected SharedUI/VoicePiSharedComponents.swift at \(sharedComponentsURL.path)"
        )
        filesToScan.append(sharedComponentsURL)

        XCTAssertGreaterThanOrEqual(
            filesToScan.count,
            20,
            "Static color guard scanned suspiciously few Swift files (\(filesToScan.count))"
        )

        let forbiddenPatterns: [(label: String, regex: NSRegularExpression)] = [
            ("Color(hex:", try NSRegularExpression(pattern: #"\bColor\s*\(\s*hex\s*:"#)),
            ("Color(red:", try NSRegularExpression(pattern: #"\bColor\s*\(\s*(?:\.[a-zA-Z0-9_]+\s*,\s*)?red\s*:"#)),
            ("UIColor(red:", try NSRegularExpression(pattern: #"\bUIColor\s*\(\s*red\s*:"#)),
            ("UIColor(displayP3Red:", try NSRegularExpression(pattern: #"\bUIColor\s*\(\s*displayP3Red\s*:"#)),
        ]

        var violations: [String] = []

        for fileURL in filesToScan {
            XCTAssertNotEqual(fileURL.lastPathComponent, "VoicePiTheme.swift")
            let contents = try String(contentsOf: fileURL, encoding: .utf8)
            let lines = contents.components(separatedBy: .newlines)

            for (index, line) in lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") || trimmed.hasPrefix("*") || trimmed.hasPrefix("///") {
                    continue
                }
                let range = NSRange(line.startIndex..<line.endIndex, in: line)
                for pattern in forbiddenPatterns {
                    if pattern.regex.firstMatch(in: line, options: [], range: range) != nil {
                        let relativePath = fileURL.path.replacingOccurrences(of: projectRoot.path + "/", with: "")
                        violations.append("\(relativePath):\(index + 1) matched forbidden \(pattern.label) -> \(trimmed)")
                    }
                }
            }
        }

        XCTAssertTrue(
            violations.isEmpty,
            "Found raw color literals outside VoicePiTheme.swift:\n" + violations.joined(separator: "\n")
        )
    }
}
