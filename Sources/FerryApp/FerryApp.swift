import AppKit
import FerryCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  var shutdown: (() -> Void)?
  let quitConfirmation = QuitConfirmation()
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    quitConfirmation.shouldTerminate()
  }
  func applicationWillTerminate(_ notification: Notification) { shutdown?() }
}

/// Applies seamless hidden-titlebar overlay chrome and synchronizes the native
/// window title whenever runtime language changes. Never touches window.appearance.
private struct WindowChromeConfigurator: NSViewRepresentable {
  let title: String
  func makeNSView(context: Context) -> ChromeView {
    let view = ChromeView()
    view.windowTitle = title
    return view
  }
  func updateNSView(_ view: ChromeView, context: Context) {
    view.windowTitle = title
    view.applyChrome()
  }
  final class ChromeView: NSView {
    var windowTitle = ""
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      applyChrome()
    }
    func applyChrome() {
      guard let window else { return }
      if window.title != windowTitle { window.title = windowTitle }
      if !window.styleMask.contains(.fullSizeContentView) {
        window.styleMask.insert(.fullSizeContentView)
      }
      window.titlebarAppearsTransparent = true
      window.titleVisibility = .hidden
      window.isMovableByWindowBackground = false
    }
  }
}

@main
struct FerryApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  @StateObject private var model = AppModel()

  var body: some Scene {
    Window(L10n.text("渡舟"), id: "main") {
      ContentView(model: model)
        .background(QuitWindowGuard(confirmation: delegate.quitConfirmation))
        .background(WindowChromeConfigurator(title: L10n.text("渡舟")))
        .environment(\.locale, model.activeLocale)
        .frame(minWidth: 900, minHeight: 640)
        .onAppear {
          delegate.shutdown = { model.shutdown() }
          delegate.quitConfirmation.pendingTaskCount = {
            model.downloadQueue.currentPendingTaskCount + (model.photoDateRepair.isBusy ? 1 : 0)
              + (model.duplicatePhotos.isBusy ? 1 : 0) + (model.mediaArchive.isBusy ? 1 : 0)
              + (model.mediaRename.isBusy ? 1 : 0) + (model.motionPhotos.isBusy ? 1 : 0)
              + (model.formatConvert.isBusy ? 1 : 0) + (model.imageCompress.isBusy ? 1 : 0)
              + (model.folderCleanup.isBusy ? 1 : 0)
          }
          model.activate()
        }
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 1100, height: 780)
    .commands {
      CommandGroup(replacing: .newItem) {}
      CommandGroup(replacing: .appSettings) {
        Button(L10n.text("设置…")) {
          NSApp.activate(ignoringOtherApps: true)
          NSApp.windows.first?.makeKeyAndOrderFront(nil)
          model.selectPage(.settings)
        }
        .keyboardShortcut(",", modifiers: .command)
      }
      CommandGroup(after: .sidebar) {
        Button(model.sidebarCollapsed ? L10n.text("显示侧边栏") : L10n.text("隐藏侧边栏")) {
          model.toggleSidebar()
        }
        .keyboardShortcut("\\", modifiers: .command)
      }
      CommandMenu(L10n.text("传输")) {
        Button(L10n.text("连接手机")) { model.connect() }.disabled(model.connectionActionsBlocked)
          .keyboardShortcut("r", modifiers: [.command, .shift])
        Button(L10n.text("刷新目录")) { model.loadDirectory() }.disabled(
          model.selectedPage != .browser || model.busy || model.storages.isEmpty
        )
        .keyboardShortcut("r")
        Button(model.downloadQueue.hasPendingTasks ? L10n.text("加入下载队列") : L10n.text("下载所选项目")) {
          model.download()
        }.disabled(
          model.fileActionsBlocked || model.selection.isEmpty
        )
        .keyboardShortcut("d")
        Button(L10n.text("预览所选文件")) { model.previewSelection() }
          .disabled(model.previewActionsBlocked || model.previewableSelection == nil)
          .keyboardShortcut("y")
      }
    }
  }
}
