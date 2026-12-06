import Foundation
import Testing
import VinduCore
import VinduDaemonSupport

struct ConfigurationSaveTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vindu-save-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func savesValidSnapshotAtomicallyAndCreatesParentDirectory() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let configPath = root.appendingPathComponent("nested/vindu.toml").path
        let controller = ConfigurationController(path: configPath)
        let base = try ConfigurationCompiler().compile(Data("schema = 1\n".utf8)).get()
        let updated = ConfigurationSnapshot(
            schema: base.schema,
            layout: LayoutConfiguration(kind: .master,
                                        innerGap: 10,
                                        outerGap: 20,
                                        dwindle: base.layout.dwindle,
                                        master: base.layout.master),
            focus: base.focus,
            workspaces: base.workspaces,
            ui: base.ui,
            keyboard: base.keyboard,
            startup: base.startup,
            windows: base.windows
        )

        let result = controller.save(updated)
        guard case .activated(let saved) = result else {
            Issue.record("expected activated result, got \(result)")
            return
        }
        #expect(saved == updated)
        #expect(controller.activeSnapshot == updated)
        #expect(FileManager.default.fileExists(atPath: configPath))

        let reloaded = controller.reload()
        #expect(reloaded == .activated(updated))
    }

    @Test func rejectsInvalidSnapshotWithoutTouchingExistingFile() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let configPath = root.appendingPathComponent("vindu.toml").path
        let initialText = "schema = 1\n[layout]\ninner_gap = 6\n"
        try Data(initialText.utf8).write(to: URL(fileURLWithPath: configPath))

        let controller = ConfigurationController(path: configPath)
        _ = controller.loadExplicit()
        let initialSnapshot = try #require(controller.activeSnapshot)

        let invalid = ConfigurationSnapshot(
            schema: 1,
            layout: LayoutConfiguration(kind: .dwindle,
                                        innerGap: 999,
                                        outerGap: 12,
                                        dwindle: initialSnapshot.layout.dwindle,
                                        master: initialSnapshot.layout.master),
            focus: initialSnapshot.focus,
            workspaces: initialSnapshot.workspaces,
            ui: initialSnapshot.ui,
            keyboard: initialSnapshot.keyboard,
            startup: initialSnapshot.startup,
            windows: initialSnapshot.windows
        )

        let result = controller.save(invalid)
        guard case .rejected(let diagnostics) = result else {
            Issue.record("expected rejected result, got \(result)")
            return
        }
        #expect(diagnostics.contains { $0.message.contains("between 0 and 256") })
        #expect(controller.activeSnapshot == initialSnapshot)
        #expect(try String(contentsOfFile: configPath, encoding: .utf8) == initialText)
    }
}
