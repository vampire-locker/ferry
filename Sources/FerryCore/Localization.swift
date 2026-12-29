import Foundation

public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
  case system
  case simplifiedChinese = "zh-Hans"
  case english = "en"

  public var id: Self { self }
  public var title: String {
    switch self {
    case .system: return L10n.text("跟随系统")
    case .simplifiedChinese: return "简体中文"
    case .english: return "English"
    }
  }

  public var resolvedIdentifier: String {
    guard self == .system else { return rawValue }
    // Read macOS's global language list first so switching back from an explicit
    // per-app AppleLanguages override to "System" resolves immediately at runtime.
    let globalLanguages =
      UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"]
      as? [String]
    let candidates =
      (globalLanguages?.isEmpty == false ? globalLanguages! : Locale.preferredLanguages)
    for preferred in candidates {
      let base = preferred.split(separator: "-").first.map(String.init)
      if let supported = Self.allCases.first(where: {
        $0 != .system && $0.rawValue.split(separator: "-").first.map(String.init) == base
      }) {
        return supported.rawValue
      }
    }
    return Self.simplifiedChinese.rawValue
  }
}

/// Keeps interpolated file names and numbers separate from translation keys.
public struct LocalizedMessage: ExpressibleByStringLiteral, ExpressibleByStringInterpolation {
  let key: String
  let arguments: [String]
  public init(stringLiteral value: String) {
    key = value
    arguments = []
  }
  public init(stringInterpolation value: StringInterpolation) {
    key = value.key
    arguments = value.arguments
  }
  public struct StringInterpolation: StringInterpolationProtocol {
    var key = ""
    var arguments: [String] = []
    public init(literalCapacity: Int, interpolationCount: Int) {
      key.reserveCapacity(literalCapacity)
      arguments.reserveCapacity(interpolationCount)
    }
    public mutating func appendLiteral(_ value: String) { key += value }
    public mutating func appendInterpolation<T>(_ value: T) {
      key += "%@"
      arguments.append(String(describing: value))
    }
  }
}

private final class LocalizationStore: @unchecked Sendable {
  private let lock = NSLock()
  private var explicitOverride: AppLanguage?
  private var cachedBundles: [String: Bundle] = [:]
  private lazy var resourceRoot: Bundle = {
    if let url = Bundle.main.url(forResource: "Ferry_FerryCore", withExtension: "bundle"),
      let packaged = Bundle(url: url)
    {
      return packaged
    }
    return Bundle.module
  }()

  func setLanguage(_ language: AppLanguage) {
    lock.lock()
    explicitOverride = language
    lock.unlock()
  }

  func resetOverride() {
    lock.lock()
    explicitOverride = nil
    lock.unlock()
  }

  func currentLanguageIdentifier() -> String {
    lock.lock()
    let override = explicitOverride
    lock.unlock()
    if let override { return override.resolvedIdentifier }
    let preference =
      AppLanguage(rawValue: UserDefaults.standard.string(forKey: L10n.languagePreferenceKey) ?? "")
      ?? .system
    return preference.resolvedIdentifier
  }

  func currentBundle(for identifier: String) -> Bundle {
    lock.lock()
    defer { lock.unlock() }
    if let existing = cachedBundles[identifier] { return existing }
    let path =
      resourceRoot.path(forResource: identifier, ofType: "lproj")
      ?? resourceRoot.path(forResource: identifier.lowercased(), ofType: "lproj")
    let resolved = path.flatMap { Bundle(path: $0) } ?? resourceRoot
    cachedBundles[identifier] = resolved
    return resolved
  }
}

public enum L10n {
  public static let languagePreferenceKey = "appLanguage"
  private static let store = LocalizationStore()

  public static var languageIdentifier: String {
    store.currentLanguageIdentifier()
  }

  public static var locale: Locale {
    Locale(identifier: languageIdentifier)
  }

  /// Applies a new language at runtime in a thread-safe way.
  /// Callers should block switching while an active transfer or local tool
  /// task is running so a single operation never mixes languages.
  public static func setLanguage(_ language: AppLanguage) {
    store.setLanguage(language)
  }

  /// Clears any runtime override and falls back to UserDefaults.standard.
  public static func resetRuntimeLanguage() {
    store.resetOverride()
  }

  public static func text(_ message: LocalizedMessage) -> String {
    let identifier = languageIdentifier
    let bundle = store.currentBundle(for: identifier)
    let format = bundle.localizedString(
      forKey: message.key, value: message.key, table: "Localizable")
    guard !message.arguments.isEmpty else { return format }
    return String(
      format: format, locale: Locale(identifier: identifier),
      arguments: message.arguments.map { $0 as CVarArg })
  }
}
