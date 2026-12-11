import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers

class MainFlutterWindow: NSWindow {
  private var fileAccess: [String: (url: URL, count: Int)] = [:]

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
        result(nil)
        return
      }
      self.handleProjectFile(call, result: result)
    }

    self.isOpaque = false
    self.backgroundColor = .clear

    super.awakeFromNib()
  }

  private func handleProjectFile(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let arguments = call.arguments as? [String: String] ?? [:]
    switch call.method {
    case "open", "save":
      let panel: NSSavePanel = call.method == "open" ? NSOpenPanel() : NSSavePanel()
      panel.title = call.method == "open" ? "Open Project" : "Save Project"
      if let fileExtension = arguments["extension"],
         let type = UTType(filenameExtension: fileExtension) {
        panel.allowedContentTypes = [type]
        panel.allowsOtherFileTypes = false
      }
      panel.nameFieldStringValue = arguments["name"] ?? ""
      panel.beginSheetModal(for: self) { response in
        let url = response == .OK ? panel.url : nil
        if let url = url, url.pathExtension.lowercased() == "pgrid" {
          self.saveBookmark(url)
        }
        result(url?.path)
      }
    case "beginAccess":
      result(arguments["path"].map(beginAccess) ?? false)
    case "remember":
      if let path = arguments["path"] {
        saveBookmark(URL(fileURLWithPath: path))
      }
      result(nil)
    case "endAccess":
      if let path = arguments["path"], let access = fileAccess[path] {
        if access.count == 1 {
          access.url.stopAccessingSecurityScopedResource()
          fileAccess.removeValue(forKey: path)
        } else {
          fileAccess[path] = (access.url, access.count - 1)
        }
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func saveBookmark(_ url: URL) {
    if let data = try? url.bookmarkData(options: .withSecurityScope) {
      UserDefaults.standard.set(data, forKey: "ProjectBookmark:" + url.path)
    }
  }

  private func beginAccess(_ path: String) -> Bool {
    if let access = fileAccess[path] {
      fileAccess[path] = (access.url, access.count + 1)
      return true
    }
    guard let data = UserDefaults.standard.data(forKey: "ProjectBookmark:" + path) else {
      return false
    }
    var stale = false
    guard let url = try? URL(
      resolvingBookmarkData: data,
      options: .withSecurityScope,
      relativeTo: nil,
      bookmarkDataIsStale: &stale
    ), url.path == path, url.startAccessingSecurityScopedResource() else {
      return false
    }
    if stale { saveBookmark(url) }
    fileAccess[path] = (url, 1)
    return true
  }
}
