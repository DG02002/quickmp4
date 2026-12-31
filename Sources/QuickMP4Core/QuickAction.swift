import AppKit
import Foundation

struct QuickAction {
  var workflow = StandardPaths.workflow
  var binary = StandardPaths.homebrewBinary
  var folders = [StandardPaths.support, StandardPaths.logs]
  var queueLock = StandardPaths.queueLock
  var discard: (URL) throws -> Void = {
    unsafe try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
  }

  enum Status: Equatable {
    case missing
    case current
    case different
  }

  var status: Status {
    guard POSIX.linkExists(workflow.path(percentEncoded: false)) else { return .missing }
    let isCurrent = contents.allSatisfy { name, wanted in
      let data = try? Data(contentsOf: workflow.appending(path: name))
      let found = data.flatMap {
        unsafe try? PropertyListSerialization.propertyList(from: $0, format: nil) as? NSDictionary
      }
      return found == wanted as NSDictionary
    }
    return isCurrent ? .current : .different
  }

  func install() throws -> [String] {
    var messages: [String] = []
    let folder = workflow.deletingLastPathComponent()
    let manager = FileManager.default
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    let temporary = folder.appending(path: ".QuickMP4-\(getpid()).workflow")
    try? manager.removeItem(at: temporary)
    defer { try? manager.removeItem(at: temporary) }
    for (name, value) in contents {
      let data = try PropertyListSerialization.data(
        fromPropertyList: value, format: .xml, options: 0)
      let url = temporary.appending(path: name)
      try manager.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(to: url)
    }
    switch status {
    case .missing: break
    case .current: try manager.removeItem(at: workflow)
    case .different:
      try discard(workflow)
      messages.append("Moved the older Quick Action to the Trash.")
    }
    try manager.moveItem(at: temporary, to: workflow)
    messages.append("Added QuickMP4 to Finder. Right-click a video, then Quick Actions, QuickMP4.")
    if !manager.isExecutableFile(atPath: binary) {
      messages.append("Note: the action needs \(binary), which isn't installed yet.")
    }
    return messages
  }

  func uninstall() throws -> [String] {
    let hasLock = POSIX.linkExists(queueLock.path(percentEncoded: false))
    let lock = hasLock ? try? FileLock(queueLock) : nil
    if let lock, !lock.tryLock() {
      throw QuickMP4Error(
        "QuickMP4 is still in the menu bar. Finish or cancel the queue, choose Close, "
          + "then try again.")
    }
    var messages: [String] = []
    for url in [workflow] + folders where POSIX.linkExists(url.path(percentEncoded: false)) {
      try discard(url)
      messages.append("Moved to the Trash: \(url.path(percentEncoded: false))")
    }
    withExtendedLifetime(lock) {}
    return messages.isEmpty ? ["There was nothing to remove."] : messages
  }

  static func refreshServices() { NSUpdateDynamicServices() }

  private var script: String {
    """
    BIN='\(binary)'
    if [[ ! -x "$BIN" ]]; then
      /usr/bin/osascript -e 'display alert "QuickMP4 isn’t installed" message "Install it with Homebrew, or remove this Quick Action."'
      exit 0
    fi
    "$BIN" --finder "$@" </dev/null >/dev/null 2>&1 &!
    """
  }

  private var contents: [(String, [String: Any])] {
    let service: [String: Any] = [
      "NSBackgroundColorName": "background", "NSIconName": "NSTouchBarCommunicationVideo",
      "NSMenuItem": ["default": "QuickMP4"], "NSMessage": "runWorkflowAsService",
      "NSRequiredContext": ["NSApplicationIdentifier": "com.apple.finder"],
      "NSSendFileTypes": ["public.item"],
    ]
    let text: [String: Any] = ["Container": "List", "Types": ["com.apple.cocoa.string"]]
    let action: [String: Any] = [
      "AMAccepts": text.merging(["Optional": true]) { $1 }, "AMActionVersion": "2.0.3",
      "AMApplication": ["Automator"],
      "AMParameterProperties": [
        "COMMAND_STRING": [String: Any](), "CheckedForUserDefaultShell": [String: Any](),
        "inputMethod": [String: Any](), "shell": [String: Any](), "source": [String: Any](),
      ],
      "AMProvides": text,
      "ActionBundlePath": "/System/Library/Automator/Run Shell Script.action",
      "ActionName": "Run Shell Script",
      "ActionParameters": [
        "COMMAND_STRING": script, "CheckedForUserDefaultShell": true, "inputMethod": 1,
        "shell": "/bin/zsh", "source": "",
      ],
      "BundleIdentifier": "com.apple.RunShellScript", "CFBundleVersion": "2.0.3",
      "CanShowSelectedItemsWhenRun": false, "CanShowWhenRun": true,
      "Category": ["AMCategoryUtilities"], "Class Name": "RunShellScriptAction",
      "InputUUID": "5B7C2B5E-7C0B-4C5B-9E0B-6A2C2F0D1A01",
      "OutputUUID": "5B7C2B5E-7C0B-4C5B-9E0B-6A2C2F0D1A02",
      "UUID": "5B7C2B5E-7C0B-4C5B-9E0B-6A2C2F0D1A03", "Keywords": ["Shell", "Script"],
      "UnlocalizedApplications": ["Automator"], "isViewVisible": 1,
    ]
    let finder = "/System/Library/CoreServices/Finder.app"
    let files = "com.apple.Automator.fileSystemObject"
    let nothing = "com.apple.Automator.nothing"
    let document: [String: Any] = [
      "AMApplicationBuild": "531", "AMApplicationVersion": "2.10", "AMDocumentVersion": "2",
      "actions": [["action": action, "isViewVisible": 1] as [String: Any]],
      "connectors": [String: Any](),
      "workflowMetaData": [
        "applicationBundleID": "com.apple.finder",
        "applicationBundleIDsByPath": [finder: "com.apple.finder"], "applicationPath": finder,
        "applicationPaths": [finder], "inputTypeIdentifier": files,
        "outputTypeIdentifier": nothing, "presentationMode": 15, "processesInput": false,
        "serviceApplicationBundleID": "com.apple.finder", "serviceApplicationPath": finder,
        "serviceInputTypeIdentifier": files, "serviceOutputTypeIdentifier": nothing,
        "serviceProcessesInput": false, "systemImageName": "NSTouchBarCommunicationVideo",
        "useAutomaticInputType": false,
        "workflowTypeIdentifier": "com.apple.Automator.servicesMenu",
      ] as [String: Any],
    ]
    return [
      ("Contents/Info.plist", ["NSServices": [service]]),
      ("Contents/document.wflow", document),
    ]
  }
}
