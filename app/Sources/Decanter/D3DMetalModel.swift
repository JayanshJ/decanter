import AppKit
import DecanterCore
import UniformTypeIdentifiers

/// Adding and removing the person's own copy of Apple's D3DMetal (from the Game Porting Toolkit).
extension AppModel {
    /// The graphics layers a bottle on this engine can use. Reads `d3dmetal`, so views that
    /// show it update when a copy is added or removed.
    func graphicsChoices(_ engine: Engine) -> [GraphicsMode] {
        GraphicsMode.allCases.filter { engine.supports($0, d3dmetal: d3dmetal) }
    }

    func chooseD3DMetal() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        if let dmg = UTType(filenameExtension: "dmg") { panel.allowedContentTypes = [dmg, .folder, .volume] }
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.prompt = "Add"
        panel.message = "Choose Apple’s Game Porting Toolkit disk image (.dmg), or the volume it opens as."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addD3DMetal(from: url)
    }

    func addD3DMetal(from url: URL) {
        guard !d3dmetalAdding else { return }
        d3dmetalAdding = true
        d3dmetalProblem = nil
        let store = D3DMetalStore(dataRoot: dataRoot)
        Task {
            do {
                let copy = try await store.add(from: url)
                d3dmetal = copy
                addLog(AppInfo.name, .info, "Added D3DMetal \(copy.version ?? "(unknown version)") from \(url.lastPathComponent)")
            } catch {
                d3dmetalProblem = error.localizedDescription
                addLog(AppInfo.name, .stderr, "Adding D3DMetal failed: \(error.localizedDescription)")
            }
            d3dmetalAdding = false
        }
    }

    func removeD3DMetal() {
        do {
            try D3DMetalStore(dataRoot: dataRoot).remove()
            d3dmetal = nil
            addLog(AppInfo.name, .info, "Removed D3DMetal")
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
