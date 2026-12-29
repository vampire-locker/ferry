import AppKit
import FerryCore
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
  case general, transfers, usb, demo, about

  var id: Self { self }
  var title: String {
    switch self {
    case .general: return L10n.text("外观与语言")
    case .transfers: return L10n.text("浏览与下载")
    case .usb: return L10n.text("USB 连接")
    case .demo: return L10n.text("体验与测试")
    case .about: return L10n.text("关于与诊断")
    }
  }
  var symbol: String {
    switch self {
    case .general: return "paintbrush"
    case .transfers: return "arrow.down.doc"
    case .usb: return "cable.connector"
    case .demo: return "play.rectangle"
    case .about: return "info.circle"
    }
  }
}

struct SettingsView: View {
  @ObservedObject var model: AppModel
  @Environment(\.colorScheme) private var colorScheme
  @State private var section: SettingsSection
  @State private var copiedDiagnostics = false

  init(model: AppModel, initialSection: SettingsSection = .general) {
    self.model = model
    _section = State(initialValue: initialSection)
  }

  private var appVersion: String {
    model.appVersion
  }

  private var isDarkResolved: Bool { colorScheme == .dark }

  private var diagnosticText: String {
    let resolved = isDarkResolved ? "dark" : "light"
    return AppDiagnostics.format(model.makeDiagnosticsSnapshot(resolvedAppearance: resolved))
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        VStack(alignment: .leading, spacing: 4) {
          Text(L10n.text("设置"))
            .font(.system(size: 21, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)
          Text(L10n.text("调整外观语言、下载归档、USB 接管及诊断信息"))
            .font(.system(size: 13))
            .foregroundStyle(FerryTheme.muted)
        }

        sectionBar

        switch section {
        case .general: generalSection
        case .transfers: transfersSection
        case .usb: usbSection
        case .demo: demoSection
        case .about: aboutSection
        }
      }
      .padding(.horizontal, 36)
      .padding(.top, 38)
      .padding(.bottom, 36)
      .frame(maxWidth: 880, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .center)
    }
    .background(FerryTheme.canvasBackground)
  }

  private var sectionBar: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 4) {
        ForEach(SettingsSection.allCases) { item in
          let active = section == item
          Button {
            section = item
          } label: {
            HStack(spacing: 6) {
              Image(systemName: item.symbol)
                .font(.system(size: 12.5, weight: active ? .medium : .regular))
              Text(item.title)
                .font(.system(size: 12.5, weight: active ? .semibold : .medium))
            }
            .foregroundStyle(active ? FerryTheme.inkStrong : FerryTheme.muted)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(
              active ? FerryTheme.segActiveBackground : .clear,
              in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .shadow(color: active ? FerryTheme.shadowTiny : .clear, radius: 2, y: 1)
          }
          .buttonStyle(.plain)
        }
      }
      .padding(3)
      .background(FerryTheme.segTrack, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .strokeBorder(FerryTheme.subtleBorder, lineWidth: 1)
          .allowsHitTesting(false)
      }
    }
  }

  private var generalSection: some View {
    VStack(alignment: .leading, spacing: 14) {
      FerryCard(padding: 18) {
        VStack(alignment: .leading, spacing: 14) {
          ThemePreviewStage(isDark: isDarkResolved, appearance: model.appearance)

          VStack(alignment: .leading, spacing: 3) {
            Text(L10n.text("外观"))
              .font(.system(size: 14.5, weight: .semibold))
              .foregroundStyle(FerryTheme.inkStrong)
            Text(L10n.text("跟随 macOS 系统外观，或手动固定为浅色或深色。"))
              .font(.system(size: 12.5))
              .foregroundStyle(FerryTheme.muted)
          }

          HStack(spacing: 12) {
            ForEach(AppAppearance.allCases) { item in
              ThemeOptionCard(
                appearance: item,
                active: model.appearance == item
              ) { model.setAppearance(item) }
            }
          }
        }
      }

      FerryCard(padding: 18) {
        VStack(alignment: .leading, spacing: 14) {
          HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
              HStack(spacing: 7) {
                Image(systemName: "globe")
                  .font(.system(size: 14))
                  .foregroundStyle(FerryTheme.inkSecondary)
                Text(L10n.text("语言"))
                  .font(.system(size: 14.5, weight: .semibold))
                  .foregroundStyle(FerryTheme.inkStrong)
              }
              Text(L10n.text("切换后立即生效，同步更新界面及后续传输引擎提示。"))
                .font(.system(size: 12.5))
                .foregroundStyle(FerryTheme.muted)
            }
            Spacer(minLength: 8)
            Text(L10n.languageIdentifier == "en" ? "English" : "简体中文")
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(FerryTheme.inkSecondary)
              .padding(.horizontal, 10).padding(.vertical, 4)
              .background(FerryTheme.surfaceSubtle, in: Capsule())
          }

          HStack(spacing: 12) {
            ForEach(AppLanguage.allCases) { lang in
              LanguageOptionCard(
                language: lang,
                active: model.languagePreference == lang,
                disabled: model.languageActionsBlocked
              ) { model.setLanguage(lang) }
            }
          }

          if model.languageActionsBlocked {
            FerryNoticeBanner(
              message: L10n.text("传输或本地工具正在运行时暂不可切换语言，以避免单次任务混用多种语言。"))
          }
        }
      }

      FerryCard(padding: 20) {
        FerrySwitchRow(
          L10n.text("默认收起左侧边栏"),
          subtitle: L10n.text("也可随时按 ⌘\\ 快速切换；收起后将鼠标移至窗口左缘可临时展开侧栏。"),
          isOn: Binding(get: { model.sidebarCollapsed }, set: { model.setSidebarCollapsed($0) })
        )
      }
    }
  }

  private var transfersSection: some View {
    VStack(alignment: .leading, spacing: 18) {
      FerryCard(padding: 20) {
        VStack(alignment: .leading, spacing: 14) {
          Text(L10n.text("文件显示"))
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)
          FerrySwitchRow(
            L10n.text("显示隐藏文件和文件夹"),
            subtitle: L10n.text("默认隐藏名称以“.”开头的项目；关闭时，下载也会跳过隐藏文件和文件夹，包括所选文件夹内部的隐藏项目。"),
            isOn: Binding(get: { model.showHiddenFiles }, set: { model.setShowHiddenFiles($0) }),
            disabled: model.busy
          )
        }
      }

      FerryCard(padding: 20) {
        VStack(alignment: .leading, spacing: 16) {
          Text(L10n.text("下载"))
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)

          HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
              Text(L10n.text("默认保存位置"))
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(FerryTheme.inkStrong)
              Text(model.destination.path)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(FerryTheme.muted)
                .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            Button(L10n.text("选择文件夹…")) { model.chooseDestination() }
              .buttonStyle(FerrySecondaryButtonStyle(compact: true))
              .disabled(model.busy)
          }

          Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

          FerrySwitchRow(
            L10n.text("按拍摄年月归档图片"),
            subtitle: L10n.text("图片保存到“年份/月份”目录；优先使用 EXIF 拍摄时间，缺失时使用手机修改日期，都没有则放入“日期未知”。"),
            isOn: Binding(
              get: { model.archivePhotosByMonth }, set: { model.setArchivePhotosByMonth($0) })
          )

          Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

          FerrySwitchRow(
            L10n.text("按拍摄年月归档视频"),
            subtitle: L10n.text(
              "视频优先使用内嵌日期，缺失时使用手机修改日期，都没有则放入“日期未知”。MP4、MOV、M4V、3GP 可读取容器日期，其他格式使用手机修改日期。不解码或转码视频。"),
            isOn: Binding(
              get: { model.archiveVideosByMonth }, set: { model.setArchiveVideosByMonth($0) })
          )

          Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

          FerrySwitchRow(
            L10n.text("将照片创建日期设为拍摄时间"),
            subtitle: L10n.text("仅读取照片的 EXIF 原始日期时间；没有有效拍摄时间时保持原样。保留修改日期，不改变图片内容。"),
            isOn: Binding(
              get: { model.usePhotoCreationDate }, set: { model.setUsePhotoCreationDate($0) })
          )

          Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

          FerrySwitchRow(
            L10n.text("iPhone 实况照片自动导出伴生视频（.MOV）"),
            subtitle: L10n.text(
              "默认开启。导出 iPhone 实况照片时会将配套的 .MOV 短视频一起无损保存到同一目录并保持同名对应；把同名文件一起拖入 macOS「照片」App 即可恢复完整动态效果。"),
            isOn: Binding(
              get: { model.exportLivePhotoCompanion },
              set: { model.setExportLivePhotoCompanion($0) })
          )
        }
      }
    }
  }

  private var usbSection: some View {
    FerryCard(padding: 22) {
      VStack(alignment: .leading, spacing: 16) {
        HStack {
          Text(L10n.text("USB 连接"))
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)
          Spacer()
          HStack(spacing: 6) {
            FerryStatusDot(
              color: (model.allowPasswordlessCameraRelease || model.allowUSBCapture)
                ? FerryTheme.brand : FerryTheme.statusDisconnected,
              size: 6)
            Text(
              model.allowPasswordlessCameraRelease
                ? L10n.text("优先免密连接")
                : (model.usbCaptureAvailable
                  ? (model.allowUSBCapture ? L10n.text("已允许临时接管") : L10n.text("仅普通连接"))
                  : L10n.text("不可用"))
            )
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(FerryTheme.inkSecondary)
          }
          .padding(.horizontal, 10).padding(.vertical, 4)
          .background(FerryTheme.surfaceSubtle, in: Capsule())
        }

        FerrySwitchRow(
          L10n.text("优先免密释放系统相机占用（Android）"),
          subtitle: L10n.text(
            "连接 Android 手机时始终先尝试普通无密码连接；若被 macOS 相机服务（ptpcamerad）占用，且当前未连接 iPhone / iPad，会自动结束当前用户的相机服务并重试，避免每次弹出管理员密码。"
          ),
          isOn: Binding(
            get: { model.allowPasswordlessCameraRelease },
            set: { model.setAllowPasswordlessCameraRelease($0) }),
          disabled: model.connectionActionsBlocked
        )

        Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)

        FerrySwitchRow(
          L10n.text("允许系统授权临时接管 USB"),
          subtitle: model.usbCaptureAvailable
            ? (model.usbCaptureRequiresAdministrator
              ? L10n.text(
                "仅适用于 Android USB MTP。作为免密连接失败后的兜底方案：由 macOS 请求一次管理员授权临时接管 USB，成功后立即永久降权再浏览和下载。iPhone / iPad 通过系统原生 ImageCaptureCore 直连，无需管理员授权。"
              )
              : L10n.text(
                "仅适用于 Android USB MTP。作为免密连接失败后的兜底方案：相机服务占用手机时向 macOS 请求授权，断开或退出后归还。iPhone / iPad 通过系统原生 ImageCaptureCore 直连，无需临时接管。"))
            : L10n.text("传输引擎签名不可用于授权连接，请重新构建应用；普通 USB 连接及 iPhone / iPad 原生相册导出仍可使用。"),
          isOn: Binding(get: { model.allowUSBCapture }, set: { model.setAllowUSBCapture($0) }),
          disabled: model.connectionActionsBlocked || !model.usbCaptureAvailable
        )
      }
    }
  }

  private var demoSection: some View {
    FerryCard(padding: 22) {
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Text(L10n.text("体验与测试"))
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)
          Spacer()
          HStack(spacing: 6) {
            FerryStatusDot(
              color: model.demo ? FerryTheme.statusDemo : FerryTheme.statusDisconnected, size: 6)
            Text(model.demo ? L10n.text("演示模式") : L10n.text("正常 USB 模式"))
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(FerryTheme.inkSecondary)
          }
          .padding(.horizontal, 10).padding(.vertical, 4)
          .background(FerryTheme.surfaceSubtle, in: Capsule())
        }

        FerrySwitchRow(
          L10n.text("演示模式（示例数据）"),
          subtitle: L10n.text("使用合成文件体验浏览和下载，不连接手机，也不包含手机中的真实文件。退出演示模式后会恢复自动检测手机。"),
          isOn: Binding(get: { model.demo }, set: { model.changeMode($0) }),
          disabled: model.connectionActionsBlocked
        )
      }
    }
  }

  private var aboutSection: some View {
    VStack(alignment: .leading, spacing: 18) {
      FerryCard(padding: 22) {
        VStack(alignment: .leading, spacing: 18) {
          HStack(spacing: 14) {
            FerryBrandMark(size: 44)
            VStack(alignment: .leading, spacing: 4) {
              HStack(spacing: 8) {
                Text(L10n.text("渡舟"))
                  .font(.system(size: 17, weight: .bold))
                  .foregroundStyle(FerryTheme.inkStrong)
                Text("v\(appVersion)")
                  .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                  .foregroundStyle(FerryTheme.inkSecondary)
                  .padding(.horizontal, 8).padding(.vertical, 2)
                  .background(FerryTheme.surfaceSubtle, in: Capsule())
              }
              Text(L10n.text("面向 macOS 的只读 Android / iPhone 文件导出与本机相册整理工具。"))
                .font(.system(size: 13))
                .foregroundStyle(FerryTheme.muted)
            }
          }

          VStack(spacing: 0) {
            metaRow(
              L10n.text("平台架构"),
              "\(AppDiagnosticsSnapshot.currentOSVersion) (\(AppDiagnosticsSnapshot.currentArchitecture))",
              monospaced: true)
            metaRow(L10n.text("技术架构"), "SwiftUI · AppKit · ImageCaptureCore · Go Helper", monospaced: true)
            metaRow(L10n.text("隐私承诺"), L10n.text("纯本机运行、手机端只读、零账号与零遥测"))
            metaRow(L10n.text("开源许可"), L10n.text("MIT 协议 · 附带动态链接 libusb（LGPL-2.1-or-later）声明"), last: true)
          }
        }
      }

      FerryCard(padding: 22) {
        VStack(alignment: .leading, spacing: 14) {
          HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
              Text(L10n.text("脱敏诊断摘要"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(FerryTheme.inkStrong)
              Text(L10n.text("反馈问题时可附带以下摘要，不包含任何文件路径、文件名、设备名称或序列号。"))
                .font(.system(size: 12.5))
                .foregroundStyle(FerryTheme.muted)
            }
            Spacer(minLength: 8)
            Button {
              copyDiagnostics()
            } label: {
              HStack(spacing: 6) {
                Image(systemName: copiedDiagnostics ? "checkmark" : "doc.on.doc")
                  .font(.system(size: 12.5))
                Text(copiedDiagnostics ? L10n.text("已复制") : L10n.text("复制诊断信息"))
              }
            }
            .buttonStyle(FerrySecondaryButtonStyle(compact: true))
          }

          Text(diagnosticText)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(FerryTheme.inkSecondary)
            .lineSpacing(5)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .background(
              FerryTheme.codeBackground,
              in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
              RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(FerryTheme.subtleBorder, lineWidth: 1)
                .allowsHitTesting(false)
            }
        }
      }
    }
  }

  private func metaRow(
    _ label: String, _ value: String, monospaced: Bool = false, last: Bool = false
  ) -> some View {
    VStack(spacing: 0) {
      Rectangle().fill(FerryTheme.subtleBorder).frame(height: 1)
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        Text(label)
          .font(.system(size: 13))
          .foregroundStyle(FerryTheme.muted)
          .frame(width: 112, alignment: .leading)
        Text(value)
          .font(monospaced ? .system(size: 12.5, design: .monospaced) : .system(size: 13))
          .foregroundStyle(FerryTheme.ink)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.vertical, 10)
    }
    .padding(.bottom, last ? -4 : 0)
  }

  private func copyDiagnostics() {
    let board = NSPasteboard.general
    board.clearContents()
    board.setString(diagnosticText, forType: .string)
    copiedDiagnostics = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
      copiedDiagnostics = false
    }
  }
}

/// Live theme preview stage inspired by APKDev's AppearanceSettings mockup.
private struct ThemePreviewStage: View {
  let isDark: Bool
  let appearance: AppAppearance

  private var badgeTitle: String {
    switch appearance {
    case .light: return L10n.text("浅色")
    case .dark: return L10n.text("深色")
    case .system: return isDark ? L10n.text("跟随系统 · 深色") : L10n.text("跟随系统 · 浅色")
    }
  }

  var body: some View {
    ZStack(alignment: .topTrailing) {
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .fill(isDark ? Color(red: 0.125, green: 0.125, blue: 0.13) : Color(red: 0.91, green: 0.91, blue: 0.92))
        .overlay {
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(FerryTheme.border, lineWidth: 1)
        }

      // Mini mock window docked to the bottom edge
      VStack {
        Spacer(minLength: 26)
        HStack(spacing: 0) {
          // Mini sidebar
          VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
              Circle().fill(Color(red: 0.94, green: 0.42, blue: 0.37)).frame(width: 6, height: 6)
              Circle().fill(Color(red: 0.96, green: 0.75, blue: 0.31)).frame(width: 6, height: 6)
              Circle().fill(Color(red: 0.38, green: 0.77, blue: 0.33)).frame(width: 6, height: 6)
            }
            HStack(spacing: 5) {
              RoundedRectangle(cornerRadius: 4)
                .fill(LinearGradient(colors: [FerryTheme.brandTop, FerryTheme.brandBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 14, height: 14)
              RoundedRectangle(cornerRadius: 3)
                .fill(isDark ? Color.white.opacity(0.75) : Color.black.opacity(0.7))
                .frame(width: 36, height: 6)
            }
            VStack(alignment: .leading, spacing: 5) {
              RoundedRectangle(cornerRadius: 3)
                .fill(isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.12))
                .frame(height: 12)
              RoundedRectangle(cornerRadius: 3)
                .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                .frame(width: 64, height: 10)
              RoundedRectangle(cornerRadius: 3)
                .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                .frame(width: 50, height: 10)
            }
            Spacer(minLength: 0)
          }
          .padding(10)
          .frame(width: 106)
          .background(isDark ? Color(red: 0.105, green: 0.105, blue: 0.11) : Color(red: 0.96, green: 0.96, blue: 0.965))

          Rectangle()
            .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
            .frame(width: 1)

          // Mini content
          VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
              RoundedRectangle(cornerRadius: 3)
                .fill(isDark ? Color.white.opacity(0.72) : Color.black.opacity(0.72))
                .frame(width: 96, height: 8)
              RoundedRectangle(cornerRadius: 3)
                .fill(isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.18))
                .frame(width: 150, height: 5)
            }
            RoundedRectangle(cornerRadius: 8)
              .fill(isDark ? Color(red: 0.12, green: 0.12, blue: 0.13) : Color.white)
              .overlay {
                RoundedRectangle(cornerRadius: 8)
                  .strokeBorder(isDark ? Color.white.opacity(0.1) : Color.black.opacity(0.08), lineWidth: 1)
              }
              .overlay {
                VStack(spacing: 6) {
                  RoundedRectangle(cornerRadius: 5)
                    .fill(isDark ? Color.white.opacity(0.1) : Color.black.opacity(0.07))
                    .frame(width: 22, height: 22)
                  RoundedRectangle(cornerRadius: 3)
                    .fill(isDark ? Color.white.opacity(0.78) : Color.black.opacity(0.8))
                    .frame(width: 58, height: 12)
                }
              }
              .frame(height: 66)
            Spacer(minLength: 0)
          }
          .padding(14)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(isDark ? Color(red: 0.075, green: 0.075, blue: 0.082) : Color.white)
        }
        .frame(maxWidth: 420)
        .frame(height: 118)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10))
        .overlay {
          UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10)
            .strokeBorder(isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.1), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(isDark ? 0.45 : 0.12), radius: 14, y: 4)
      }
      .frame(maxWidth: .infinity, alignment: .bottom)
      .padding(.horizontal, 24)

      Text(badgeTitle)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(isDark ? Color.white.opacity(0.88) : .white)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.55), in: Capsule())
        .padding(10)
    }
    .frame(height: 142)
    .clipped()
  }
}

private struct ThemeOptionCard: View {
  let appearance: AppAppearance
  let active: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: 8) {
        ZStack {
          if appearance == .system {
            HStack(spacing: 0) {
              miniThumb(dark: false)
              miniThumb(dark: true)
            }
          } else {
            miniThumb(dark: appearance == .dark)
          }
        }
        .frame(height: 50)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(FerryTheme.border, lineWidth: 1)
        }

        Text(appearance.title)
          .font(.system(size: 12.5, weight: active ? .semibold : .medium))
          .foregroundStyle(active ? FerryTheme.inkStrong : FerryTheme.inkSecondary)
      }
      .padding(8)
      .frame(maxWidth: .infinity)
      .background(
        active ? FerryTheme.selectedSurface : FerryTheme.surfaceSoft,
        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
      )
      .overlay {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(active ? FerryTheme.focusBorder : FerryTheme.border, lineWidth: active ? 1.25 : 1)
      }
    }
    .buttonStyle(.plain)
  }

  private func miniThumb(dark: Bool) -> some View {
    HStack(spacing: 0) {
      VStack(spacing: 4) {
        RoundedRectangle(cornerRadius: 2)
          .fill(dark ? Color.white.opacity(0.24) : Color.black.opacity(0.16))
          .frame(height: 5)
        RoundedRectangle(cornerRadius: 2)
          .fill(dark ? Color.white.opacity(0.1) : Color.black.opacity(0.08))
          .frame(height: 4)
        Spacer(minLength: 0)
      }
      .padding(6)
      .frame(width: 24)
      .background(dark ? Color(red: 0.13, green: 0.13, blue: 0.15) : Color(red: 0.94, green: 0.94, blue: 0.95))

      VStack(alignment: .leading, spacing: 4) {
        RoundedRectangle(cornerRadius: 2)
          .fill(dark ? Color.white.opacity(0.55) : Color.black.opacity(0.55))
          .frame(width: 24, height: 4)
        RoundedRectangle(cornerRadius: 3)
          .fill(dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .padding(6)
      .background(dark ? Color(red: 0.08, green: 0.08, blue: 0.09) : Color.white)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

private struct LanguageOptionCard: View {
  let language: AppLanguage
  let active: Bool
  let disabled: Bool
  let action: () -> Void

  private var glyph: String {
    switch language {
    case .system: return "A/文"
    case .simplifiedChinese: return "中"
    case .english: return "En"
    }
  }

  var body: some View {
    Button(action: action) {
      HStack(spacing: 11) {
        Text(glyph)
          .font(.system(size: 11.5, weight: .semibold, design: .rounded))
          .foregroundStyle(active ? FerryTheme.primaryInk : FerryTheme.inkSecondary)
          .frame(minWidth: 34, minHeight: 28)
          .padding(.horizontal, 6)
          .background(
            active ? FerryTheme.primaryBackground : FerryTheme.surface,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
          )
          .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
              .strokeBorder(active ? FerryTheme.primaryBackground : FerryTheme.border, lineWidth: 1)
          }

        Text(language.title)
          .font(.system(size: 13, weight: active ? .semibold : .medium))
          .foregroundStyle(active ? FerryTheme.inkStrong : FerryTheme.inkSecondary)
          .lineLimit(1)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity)
      .background(
        active ? FerryTheme.selectedSurface : FerryTheme.surfaceSoft,
        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
      )
      .overlay {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
          .strokeBorder(active ? FerryTheme.focusBorder : FerryTheme.border, lineWidth: active ? 1.25 : 1)
      }
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .opacity(disabled ? 0.45 : 1)
  }
}
