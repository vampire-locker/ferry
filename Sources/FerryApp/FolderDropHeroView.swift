import AppKit
import FerryCore
import SwiftUI
import UniformTypeIdentifiers

/// Validates a Finder drag-and-drop payload and resolves a single local folder.
/// Strictly read-only: callers only trigger a scan/preview, never a mutation.
enum FolderDropValidation {
  enum Outcome: Equatable {
    case directory(URL)
    case rejected(String)
  }

  static func validate(urls: [URL]) -> Outcome {
    guard urls.count == 1, let url = urls.first else {
      return .rejected(L10n.text("请一次只拖入一个文件夹。"))
    }
    guard url.isFileURL else {
      return .rejected(L10n.text("仅支持拖入本机文件夹。"))
    }
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
      isDirectory.boolValue
    else {
      return .rejected(L10n.text("请拖入文件夹，不要拖入单个文件。"))
    }
    return .directory(url)
  }

  static func handleProviders(
    _ providers: [NSItemProvider],
    disabled: Bool,
    onResult: @escaping @MainActor (Outcome) -> Void
  ) -> Bool {
    guard !disabled else { return false }
    let fileProviders = providers.filter {
      $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
    }
    guard !fileProviders.isEmpty else { return false }
    if fileProviders.count > 1 {
      Task { @MainActor in onResult(.rejected(L10n.text("请一次只拖入一个文件夹。"))) }
      return true
    }
    let provider = fileProviders[0]
    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
      let url: URL?
      if let data = item as? Data {
        url = URL(dataRepresentation: data, relativeTo: nil)
      } else if let direct = item as? URL {
        url = direct
      } else if let nsURL = item as? NSURL {
        url = nsURL as URL
      } else {
        url = nil
      }
      Task { @MainActor in
        guard let url else {
          onResult(.rejected(L10n.text("未能读取拖入的文件夹路径，请点击按钮手动选择。")))
          return
        }
        onResult(validate(urls: [url]))
      }
    }
    return true
  }
}

/// Quick-open folder suggestion shown inside local tool drop stages (e.g. last download folder
/// or recently organized folders). Always triggers a strictly read-only scan.
struct QuickLocalFolder: Identifiable, Equatable {
  let url: URL
  let tag: String
  let symbol: String
  var id: String { url.path }
  var displayName: String {
    url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
  }
}

/// Sculpted monochrome drop stage matching APKDev's hero-drop visual balance.
struct FolderDropHeroView: View {
  let symbol: String
  let title: String
  let subtitle: String
  let footerNote: String
  let disabled: Bool
  var quickFolders: [QuickLocalFolder] = []
  let chooseFolder: () -> Void
  let onDropFolder: (URL) -> Void
  @State private var isTargeted = false
  @State private var dropError: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      VStack(spacing: 15) {
        FerryEmblem(symbol: symbol, compact: false)
        VStack(spacing: 5) {
          Text(isTargeted ? L10n.text("松开鼠标，立即只读扫描") : title)
            .font(.system(size: 15.5, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)
          Text(subtitle)
            .font(.system(size: 13))
            .foregroundStyle(FerryTheme.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 460)
        }
        Button(action: chooseFolder) {
          HStack(spacing: 7) {
            Image(systemName: "folder")
              .font(.system(size: 13))
            Text(L10n.text("选择文件夹…"))
          }
        }
        .buttonStyle(FerryPrimaryButtonStyle())
        .padding(.top, 4)
        .disabled(disabled)

        if !quickFolders.isEmpty {
          VStack(spacing: 7) {
            Text(L10n.text("快捷选择"))
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(FerryTheme.mutedSoft)
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: 8) {
                ForEach(quickFolders) { item in
                  Button {
                    dropError = nil
                    onDropFolder(item.url)
                  } label: {
                    HStack(spacing: 5) {
                      Image(systemName: item.symbol)
                        .font(.system(size: 11))
                        .foregroundStyle(FerryTheme.brand)
                      Text(item.displayName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(FerryTheme.ink)
                        .lineLimit(1)
                      Text(item.tag)
                        .font(.system(size: 10.5))
                        .foregroundStyle(FerryTheme.mutedSoft)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(FerryTheme.surfaceSoft, in: Capsule())
                    .overlay {
                      Capsule().strokeBorder(FerryTheme.border, lineWidth: 1)
                    }
                  }
                  .buttonStyle(.plain)
                  .disabled(disabled)
                  .help(item.url.path)
                }
              }
              .padding(.horizontal, 2)
            }
            .frame(maxWidth: 620)
          }
          .padding(.top, 4)
        }
      }
      .padding(.horizontal, 28)
      .padding(.vertical, 40)
      .frame(maxWidth: .infinity, minHeight: 248)
      .background(
        isTargeted ? FerryTheme.surfaceSubtle : FerryTheme.surface,
        in: RoundedRectangle(cornerRadius: FerryTheme.cardRadius, style: .continuous)
      )
      .overlay {
        RoundedRectangle(cornerRadius: FerryTheme.cardRadius, style: .continuous)
          .strokeBorder(
            isTargeted ? FerryTheme.focusBorder : FerryTheme.border,
            style: StrokeStyle(lineWidth: isTargeted ? 1.5 : 1, dash: isTargeted ? [6, 4] : [])
          )
          .allowsHitTesting(false)
      }
      .shadow(color: FerryTheme.shadowTiny, radius: 2, y: 1)
      .shadow(color: FerryTheme.shadowPanel, radius: 12, y: 4)
      .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
        FolderDropValidation.handleProviders(providers, disabled: disabled) { outcome in
          switch outcome {
          case .directory(let url):
            dropError = nil
            onDropFolder(url)
          case .rejected(let message):
            dropError = message
          }
        }
      }

      if let dropError {
        FerryNoticeBanner(message: dropError) { self.dropError = nil }
      }

      HStack(spacing: 6) {
        Image(systemName: "checkmark.shield")
          .font(.system(size: 12))
          .foregroundStyle(FerryTheme.mutedSoft)
        Text(footerNote)
          .font(.system(size: 12))
          .foregroundStyle(FerryTheme.mutedSoft)
      }
      .padding(.leading, 2)
    }
  }
}

/// Compact selected-folder bar inspired by APKDev's `.file-bar` header.
struct SelectedFolderCard: View {
  let folder: URL
  let disabled: Bool
  let chooseFolder: () -> Void
  let onDropFolder: (URL) -> Void
  @State private var isTargeted = false
  @State private var dropError: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 14) {
        FerryEmblem(symbol: "folder", compact: true)
        VStack(alignment: .leading, spacing: 3) {
          Text(folder.lastPathComponent.isEmpty ? folder.path : folder.lastPathComponent)
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(FerryTheme.inkStrong)
            .lineLimit(1)
          Text(folder.path)
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(FerryTheme.muted)
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
        }
        Spacer(minLength: 8)
        Button(L10n.text("更换文件夹…"), action: chooseFolder)
          .buttonStyle(FerrySecondaryButtonStyle(compact: true))
          .disabled(disabled)
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 14)
      .background(
        isTargeted ? FerryTheme.surfaceSubtle : FerryTheme.surface,
        in: RoundedRectangle(cornerRadius: FerryTheme.cardRadius, style: .continuous)
      )
      .overlay {
        RoundedRectangle(cornerRadius: FerryTheme.cardRadius, style: .continuous)
          .strokeBorder(
            isTargeted ? FerryTheme.focusBorder : FerryTheme.border,
            style: StrokeStyle(lineWidth: isTargeted ? 1.5 : 1, dash: isTargeted ? [5, 4] : [])
          )
          .allowsHitTesting(false)
      }
      .shadow(color: FerryTheme.shadowTiny, radius: 2, y: 1)
      .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
        FolderDropValidation.handleProviders(providers, disabled: disabled) { outcome in
          switch outcome {
          case .directory(let url):
            dropError = nil
            onDropFolder(url)
          case .rejected(let message):
            dropError = message
          }
        }
      }

      if let dropError {
        FerryNoticeBanner(message: dropError) { self.dropError = nil }
      }
    }
  }
}
