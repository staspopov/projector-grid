import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers

class MainFlutterWindow: NSWindow {
  // Project transitions are serialized on the Dart side. Keep the original
  // scoped URL until the corresponding read or replacement is complete.
  private var activeFile: URL?
  private var stagingDirectory: URL?
  private let denied = FlutterError(code: "access", message: "Project unavailable", details: nil)

  override func awakeFromNib() {
    NSWindow.allowsAutomaticWindowTabbing = false

    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let projectFiles = FlutterMethodChannel(
      name: "projector_grid/project_files",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    projectFiles.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterError(code: "closed", message: nil, details: nil))
        return
      }
      self.handleProjectFile(call, result: result)
    }

    self.isOpaque = false
    self.backgroundColor = .clear

    super.awakeFromNib()
  }

  private func handleProjectFile(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let arguments = call.arguments as? [String: Any] ?? [:]
    let path = arguments["path"] as? String ?? ""
    switch call.method {
    case "open", "save":
      let opening = call.method == "open"
      let panel: NSSavePanel = opening ? NSOpenPanel() : NSSavePanel()
      panel.title = opening ? "Open Project" : "Save Project"
      guard let type = UTType(filenameExtension: "pgrid"), attachedSheet == nil else {
        result(denied)
        return
      }
      panel.allowedContentTypes = [type]
      panel.allowsOtherFileTypes = false
      if !opening { panel.nameFieldStringValue = arguments["name"] as? String ?? "project.pgrid" }
      panel.beginSheetModal(for: self) { response in
        guard response == .OK, let url = panel.url else {
          result(nil)
          return
        }
        guard url.pathExtension.lowercased() == "pgrid" else {
          url.stopAccessingSecurityScopedResource()
          result(self.denied)
          return
        }
        if opening {
          // Preferences also uses this picker, without opening a session.
          defer { url.stopAccessingSecurityScopedResource() }
          guard self.remember(url) else {
            result(self.denied)
            return
          }
        } else {
          // The save panel grants access even when the file does not exist yet.
          guard self.activeFile == nil else {
            url.stopAccessingSecurityScopedResource()
            result(self.denied)
            return
          }
          self.activeFile = url
        }
        result(url.path)
      }
    case "beginAccess":
      guard activeFile == nil, let url = resolve(path) else {
        result(false)
        return
      }
      activeFile = url
      result(true)
    case "replacementDirectory":
      guard let url = activeFile, url.path == path, stagingDirectory == nil else {
        result(denied)
        return
      }
      do {
        // A grant for one file need not allow creation of siblings.
        let directory = try FileManager.default.url(
          for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true
        )
        stagingDirectory = directory
        result(directory.path)
      } catch {
        result(denied)
      }
    case "endAccess":
      guard let url = activeFile, url.path == path else {
        result(denied)
        return
      }
      if let directory = stagingDirectory {
        try? FileManager.default.removeItem(at: directory)
        stagingDirectory = nil
      }
      // A replacement may have a different file identity. Discard cached URL
      // metadata and verify the new bookmark after releasing the old grant.
      let saved = arguments["saved"] as? Bool == true
      let stored = saved && remember(URL(fileURLWithPath: path))
      url.stopAccessingSecurityScopedResource()
      activeFile = nil
      guard saved else {
        result(true)
        return
      }
      guard stored, let reopened = resolve(path) else {
        result(false)
        return
      }
      defer { reopened.stopAccessingSecurityScopedResource() }
      result(FileManager.default.isReadableFile(atPath: reopened.path))
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func remember(_ url: URL) -> Bool {
    guard let data = try? url.bookmarkData(options: .withSecurityScope) else { return false }
    UserDefaults.standard.set(data, forKey: "ProjectBookmark:" + url.path)
    return true
  }

  private func resolve(_ path: String) -> URL? {
    guard let data = UserDefaults.standard.data(forKey: "ProjectBookmark:" + path) else {
      return nil
    }
    var stale = false
    guard let url = try? URL(
      resolvingBookmarkData: data,
      options: [.withSecurityScope, .withoutUI, .withoutMounting],
      relativeTo: nil,
      bookmarkDataIsStale: &stale
    ), url.path == path, url.startAccessingSecurityScopedResource() else {
      return nil
    }
    if stale && !remember(url) {
      url.stopAccessingSecurityScopedResource()
      return nil
    }
    return url
  }
}
