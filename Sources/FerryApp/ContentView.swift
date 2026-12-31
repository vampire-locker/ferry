import FerryCore
import SwiftUI

struct ContentView: View {
  @ObservedObject var model: AppModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var sidebarPeeking = false
  @State private var peekCloseWorkItem: DispatchWorkItem?
  @State private var suppressPeekUntil = Date.distantPast

  private let sidebarWidth: CGFloat = 228

  var body: some View {
    ZStack(alignment: .leading) {
      HStack(spacing: 0) {
        if !model.sidebarCollapsed {
          sidebarContent(peeking: false)
            .frame(width: sidebarWidth)
            .frame(maxHeight: .infinity)
            .background(FerryTheme.sidebarBackground)
          Rectangle().fill(FerryTheme.border).frame(width: 1)
        }
        ZStack(alignment: .topLeading) {
          ZStack {
            RetainedBrowserHost(
              model: model,
              isVisible: model.selectedPage == .browser,
              localizationRevision: model.localizationRevision
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(model.selectedPage != .browser)
            if model.selectedPage == .downloads {
              DownloadQueueView(
                controller: model.downloadQueue,
                onOrganizeLocally: { model.openLocalToolsWithFolder($0) })
            } else if model.selectedPage == .tools {
              LocalToolsView(
                selection: Binding(
                  get: { model.selectedLocalTool }, set: { model.selectLocalTool($0) }),
                dates: model.photoDateRepair, duplicates: model.duplicatePhotos,
                archive: model.mediaArchive, rename: model.mediaRename,
                motionPhotos: model.motionPhotos,
                formatConvert: model.formatConvert,
                imageCompress: model.imageCompress,
                folderCleanup: model.folderCleanup,
                quickFolders: model.localToolQuickFolders)
            } else if model.selectedPage == .settings {
              SettingsView(model: model)
            }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(FerryTheme.canvasBackground)

          // Seamless top window-drag strip matching hiddenTitleBar overlay chrome.
          WindowDragStrip()
            .frame(height: 28)
            .frame(maxWidth: .infinity)

          if model.sidebarCollapsed {
            Button(action: toggleSidebar) {
              Image(systemName: "sidebar.leading")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(sidebarPeeking ? FerryTheme.inkStrong : FerryTheme.navIcon)
                .frame(width: 28, height: 28)
                .background(
                  sidebarPeeking ? FerryTheme.navHover : .clear,
                  in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
            .padding(.leading, 82)
            .onHover { hovering in
              if hovering { openPeek() } else { schedulePeekClose() }
            }
            .help(L10n.text("显示侧边栏（⌘\\）"))
            .accessibilityLabel(L10n.text("显示侧边栏"))
          }
        }
      }

      if model.sidebarCollapsed && !sidebarPeeking {
        Color.clear
          .frame(width: 10)
          .frame(maxHeight: .infinity)
          .padding(.top, 42)
          .contentShape(Rectangle())
          .onHover { hovering in
            if hovering { openPeek() }
          }
          .accessibilityHidden(true)
      }

      if model.sidebarCollapsed && sidebarPeeking {
        sidebarContent(peeking: true)
          .frame(width: sidebarWidth)
          .frame(maxHeight: .infinity)
          .background(
            FerryTheme.sidebarBackground,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
          )
          .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
              .strokeBorder(FerryTheme.border, lineWidth: 1)
          }
          .shadow(color: Color.black.opacity(0.18), radius: 22, x: 4, y: 6)
          .padding(.top, 42)
          .padding(.leading, 10)
          .padding(.bottom, 10)
          .onHover { hovering in
            if hovering { cancelPeekClose() } else { schedulePeekClose() }
          }
          .transition(reduceMotion ? .identity : .move(edge: .leading).combined(with: .opacity))
          .zIndex(5)
      }
    }
    .ignoresSafeArea(.container, edges: .top)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: sidebarPeeking)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.sidebarCollapsed)
    .overlay(alignment: .center) {
      ZStack {
        if model.selectedPage == .browser, let feedback = model.enqueueFeedback {
          enqueueConfirmation(feedback)
            .id(feedback.id)
            .padding(20)
            .transition(reduceMotion ? .identity : .scale(scale: 0.96).combined(with: .opacity))
        }
      }
      .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.enqueueFeedback?.id)
    }
    .background(
      PreviewKeyboardCapture {
        guard model.media.previewEntry == nil,
          !model.previewActionsBlocked, model.previewableSelection != nil
        else { return false }
        model.previewSelection()
        return true
      }
    )
    .modifier(MediaPreviewPresentation(media: model.media))
    .modifier(DownloadConflictPresentation(controller: model.downloadQueue))
    .task(id: model.enqueueFeedback?.id) {
      guard let id = model.enqueueFeedback?.id else { return }
      do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
      model.dismissEnqueueFeedback(id: id)
    }
    .onChange(of: model.selectedPage) { _, _ in
      closePeekImmediately()
    }
  }

  private func openPeek() {
    guard model.sidebarCollapsed, Date() >= suppressPeekUntil else { return }
    cancelPeekClose()
    sidebarPeeking = true
  }

  private func cancelPeekClose() {
    peekCloseWorkItem?.cancel()
    peekCloseWorkItem = nil
  }

  private func schedulePeekClose() {
    guard model.sidebarCollapsed else { return }
    cancelPeekClose()
    let work = DispatchWorkItem { sidebarPeeking = false }
    peekCloseWorkItem = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
  }

  private func closePeekImmediately() {
    cancelPeekClose()
    sidebarPeeking = false
  }

  private func toggleSidebar() {
    cancelPeekClose()
    let collapsing = !model.sidebarCollapsed
    model.toggleSidebar()
    sidebarPeeking = false
    if collapsing {
      suppressPeekUntil = Date().addingTimeInterval(0.28)
    }
  }

  private var connectionDotColor: Color {
    switch model.connectionStatus {
    case .connected: return FerryTheme.statusConnected
    case .demo: return FerryTheme.statusDemo
    case .connecting: return FerryTheme.statusConnecting
    case .disconnected: return FerryTheme.statusDisconnected
    }
  }

  private func deviceStatusSummary(showDevicePicker: Bool) -> String {
    guard showDevicePicker else { return model.deviceName }
    switch model.connectionStatus {
    case .connected: return L10n.text("已连接 · 只读模式")
    case .connecting: return L10n.text("正在连接…")
    case .demo: return model.deviceName
    case .disconnected: return L10n.text("尚未连接")
    }
  }

  private func sidebarContent(peeking: Bool) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      if !peeking {
        // Aligns toggle button with the macOS traffic-light bar, matching APKDev.
        ZStack(alignment: .trailing) {
          WindowDragStrip()
          Button(action: toggleSidebar) {
            Image(systemName: "sidebar.leading")
              .font(.system(size: 14, weight: .medium))
              .foregroundStyle(FerryTheme.navIcon)
              .frame(width: 28, height: 28)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .help(L10n.text("隐藏侧边栏（⌘\\）"))
          .accessibilityLabel(L10n.text("隐藏侧边栏"))
        }
        .frame(height: 36)
        .padding(.horizontal, 12)
      }

      HStack(spacing: 10) {
        FerryBrandMark(size: 30)
        VStack(alignment: .leading, spacing: 1) {
          Text(L10n.text("渡舟"))
            .font(.system(size: 15.5, weight: .bold))
            .foregroundStyle(FerryTheme.inkStrong)
          Text("v\(model.appVersion)")
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(FerryTheme.mutedSoft)
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 18)
      .padding(.top, peeking ? 16 : 6)
      .padding(.bottom, 18)

      ScrollView(showsIndicators: false) {
        VStack(alignment: .leading, spacing: 18) {
          VStack(alignment: .leading, spacing: 2) {
            sectionCaption(L10n.text("工作区"))
            pageButton(L10n.text("手机文件"), systemImage: "folder", page: .browser)
            pageButton(L10n.text("下载任务"), systemImage: "arrow.down.circle", page: .downloads)
            pageButton(
              L10n.text("本地工具"), systemImage: "wrench.and.screwdriver", page: .tools,
              dotColor: model.hasActiveLocalTool ? FerryTheme.brand : nil)
          }

          VStack(alignment: .leading, spacing: 8) {
            sectionCaption(L10n.text("我的设备"))

            let showDevicePicker = !model.demo && !model.usbDevices.isEmpty
            if showDevicePicker {
              Picker(
                L10n.text("选择手机"),
                selection: Binding(
                  get: { model.selectedUSBDeviceID }, set: { model.selectUSBDevice($0) }
                )
              ) {
                Text(L10n.text("请选择手机")).tag(nil as UInt64?)
                ForEach(model.usbDevices) { device in
                  Text(device.label).tag(Optional(device.id))
                }
              }
              .labelsHidden()
              .id(model.localizationRevision)
              .padding(.horizontal, 6)
              .accessibilityLabel(L10n.text("选择手机"))
              .disabled(model.connectionActionsBlocked)
            }

            HStack(spacing: 8) {
              FerryStatusDot(color: connectionDotColor, size: 6)
              Text(deviceStatusSummary(showDevicePicker: showDevicePicker))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(model.storages.isEmpty ? FerryTheme.muted : FerryTheme.inkSecondary)
                .lineLimit(2)
              Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 3)

            ForEach(model.storages) { storage in
              let active = storage.id == model.storageID && model.selectedPage == .browser
              Button {
                model.selectStorage(storage.id)
                closePeekImmediately()
              } label: {
                HStack(spacing: 8) {
                  Image(
                    systemName: model.activeDeviceKind == .appleMedia
                      ? "photo.on.rectangle" : "internaldrive"
                  )
                  .font(.system(size: 13))
                  .foregroundStyle(active ? FerryTheme.navActiveInk : FerryTheme.navIcon)
                  .frame(width: 16)
                  Text(storage.name)
                    .font(.system(size: 12.5, weight: active ? .medium : .regular))
                    .foregroundStyle(active ? FerryTheme.navActiveInk : FerryTheme.inkSecondary)
                    .lineLimit(1)
                  Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(
                  active ? FerryTheme.navActiveBackground : .clear,
                  in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .disabled(model.busy)
            }

            if !model.storages.isEmpty {
              HStack(spacing: 6) {
                Button {
                  model.connect()
                } label: {
                  Text(L10n.text("重新连接")).lineLimit(1)
                }
                .buttonStyle(FerrySecondaryButtonStyle(compact: true, fullWidth: true))
                .disabled(model.connectionActionsBlocked)
                Button {
                  model.disconnectPhone()
                } label: {
                  Text(L10n.text("断开连接")).lineLimit(1)
                }
                .buttonStyle(FerrySecondaryButtonStyle(compact: true, fullWidth: true))
                .disabled(model.connectionActionsBlocked)
                .help(L10n.text("释放手机 USB 连接并归还系统服务；再次连接需点击连接按钮。"))
              }
              .padding(.top, 2)
              if model.activeDeviceCapabilities.supportsDirectoryTree {
                FrequentDirectoriesView(model: model)
                  .padding(.top, 4)
              }
            } else {
              Button {
                model.connect()
              } label: {
                Label(
                  model.demo ? L10n.text("连接演示手机") : L10n.text("手动连接"),
                  systemImage: "cable.connector"
                )
              }
              .buttonStyle(FerrySecondaryButtonStyle(compact: true, fullWidth: true))
              .disabled(model.connectionActionsBlocked)
            }
          }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
      }

      VStack(alignment: .leading, spacing: 4) {
        Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)
          .padding(.horizontal, 10)
          .padding(.bottom, 6)
        pageButton(L10n.text("设置"), systemImage: "gearshape", page: .settings)
          .padding(.horizontal, 10)
        HStack(spacing: 6) {
          Image(systemName: "lock.shield")
            .font(.system(size: 11))
            .foregroundStyle(FerryTheme.brand)
          Text(L10n.text("手机文件只读"))
            .font(.system(size: 11.5))
            .foregroundStyle(FerryTheme.mutedSoft)
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .help(L10n.text("下载不会修改或删除手机里的原文件。"))
        if model.demo {
          Text(L10n.text("当前为示例数据，不是手机文件"))
            .font(.system(size: 11))
            .foregroundStyle(FerryTheme.warningInk)
            .padding(.horizontal, 20)
            .padding(.top, 2)
        }
      }
      .padding(.bottom, 12)
    }
  }

  private func sectionCaption(_ title: String) -> some View {
    Text(title)
      .font(.system(size: 11, weight: .medium))
      .foregroundStyle(FerryTheme.mutedSoft)
      .padding(.horizontal, 10)
      .padding(.bottom, 4)
  }

  private func pageButton(
    _ title: String, systemImage: String, page: AppPage, dotColor: Color? = nil
  ) -> some View {
    let selected = model.selectedPage == page
    return Button {
      model.selectPage(page)
      closePeekImmediately()
    } label: {
      HStack(spacing: 9) {
        Image(systemName: systemImage)
          .font(.system(size: 14, weight: selected ? .medium : .regular))
          .foregroundStyle(selected ? FerryTheme.navActiveInk : FerryTheme.navIcon)
          .frame(width: 18)
          .symbolEffect(
            .bounce, value: reduceMotion || page != .downloads ? 0 : model.enqueueRevision)
        Text(title)
          .font(.system(size: 13, weight: selected ? .medium : .regular))
          .foregroundStyle(selected ? FerryTheme.navActiveInk : FerryTheme.inkSecondary)
        Spacer(minLength: 0)
        if page == .downloads && model.downloadSummary.pendingTaskCount > 0 {
          Text("\(model.downloadSummary.pendingTaskCount)")
            .font(.system(size: 11, weight: .semibold)).monospacedDigit()
            .contentTransition(.numericText())
            .animation(
              reduceMotion ? nil : .easeOut(duration: 0.2),
              value: model.downloadSummary.pendingTaskCount
            )
            .padding(.horizontal, 7).padding(.vertical, 1.5)
            .background(FerryTheme.primaryBackground, in: Capsule())
            .foregroundStyle(FerryTheme.primaryInk)
        } else if let dotColor {
          FerryStatusDot(color: dotColor, size: 6)
        }
      }
      .padding(.horizontal, 10)
      .frame(height: 34)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        selected ? FerryTheme.navActiveBackground : .clear,
        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func enqueueConfirmation(_ feedback: EnqueueFeedback) -> some View {
    HStack(spacing: 12) {
      Image(systemName: "checkmark.circle.fill")
        .font(.title2).foregroundStyle(FerryTheme.brand)
      Text(L10n.text("已将 \(feedback.itemCount) 项加入下载队列"))
        .font(.system(size: 13.5, weight: .medium))
        .foregroundStyle(FerryTheme.inkStrong)
        .fixedSize(horizontal: false, vertical: true)
      Button(L10n.text("查看任务")) {
        model.dismissEnqueueFeedback(id: feedback.id)
        model.selectPage(.downloads)
      }
      .buttonStyle(FerrySecondaryButtonStyle(compact: true))
    }
    .padding(14)
    .frame(maxWidth: 430, alignment: .leading)
    .background(FerryTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .strokeBorder(FerryTheme.border, lineWidth: 1)
    }
    .shadow(color: Color.black.opacity(0.14), radius: 16, y: 6)
  }
}
