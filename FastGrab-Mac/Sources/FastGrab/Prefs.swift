import AppKit
import Carbon.HIToolbox

enum SaveFormat: String {
    case png, jpeg
    var fileExtension: String { self == .png ? "png" : "jpg" }
}

/// A locked selection shape for common print sizes. `ratio` is width / height.
struct SizePreset: Equatable {
    let id: String
    let menuTitle: String
    let shortTitle: String
    let ratio: CGFloat

    // Letter and Tabloid use the printable area inside 0.5-inch margins.
    static let all: [SizePreset] = [
        SizePreset(id: "4x6L", menuTitle: "4 × 6 in — Landscape", shortTitle: "4×6", ratio: 6.0 / 4.0),
        SizePreset(id: "4x6P", menuTitle: "4 × 6 in — Portrait", shortTitle: "4×6", ratio: 4.0 / 6.0),
        SizePreset(id: "5x7L", menuTitle: "5 × 7 in — Landscape", shortTitle: "5×7", ratio: 7.0 / 5.0),
        SizePreset(id: "5x7P", menuTitle: "5 × 7 in — Portrait", shortTitle: "5×7", ratio: 5.0 / 7.0),
        SizePreset(id: "letterL", menuTitle: "Letter 8.5 × 11 (inside margins) — Landscape", shortTitle: "Letter", ratio: 10.0 / 7.5),
        SizePreset(id: "letterP", menuTitle: "Letter 8.5 × 11 (inside margins) — Portrait", shortTitle: "Letter", ratio: 7.5 / 10.0),
        SizePreset(id: "tabloidL", menuTitle: "Tabloid 11 × 17 (inside margins) — Landscape", shortTitle: "Tabloid", ratio: 16.0 / 10.0),
        SizePreset(id: "tabloidP", menuTitle: "Tabloid 11 × 17 (inside margins) — Portrait", shortTitle: "Tabloid", ratio: 10.0 / 16.0),
    ]

    static func with(id: String?) -> SizePreset? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }
}

/// A side of the selection frame that a toolbar can be docked to.
enum DockEdge: String, CaseIterable {
    case right, left, top, bottom

    /// Bars on the left and right run top to bottom; bars on the top and bottom run left to right.
    var barIsVertical: Bool { self == .left || self == .right }

    var menuTitle: String {
        switch self {
        case .right: return "Dock on the right of the frame"
        case .left: return "Dock on the left of the frame"
        case .top: return "Dock above the frame"
        case .bottom: return "Dock below the frame"
        }
    }
}

/// Where a toolbar sits: docked to the middle of one side of the frame (it follows the frame),
/// or floating at a fixed spot on the screen. A floating spot is the bar's centre as a
/// fraction of the screen, so it lands in the same place on a screen of another size.
enum BarPlacement: Equatable {
    case docked(DockEdge)
    case floating(x: CGFloat, y: CGFloat, vertical: Bool)

    var stored: String {
        switch self {
        case .docked(let edge): return edge.rawValue
        case .floating(let x, let y, let vertical):
            return String(format: "float:%.4f,%.4f,%@", Double(x), Double(y), vertical ? "v" : "h")
        }
    }

    init?(stored: String) {
        if let edge = DockEdge(rawValue: stored) {
            self = .docked(edge)
            return
        }
        guard stored.hasPrefix("float:") else { return nil }
        let parts = stored.dropFirst(6).split(separator: ",")
        guard parts.count == 3, let x = Double(parts[0]), let y = Double(parts[1]),
              (0...1).contains(x), (0...1).contains(y) else { return nil }
        self = .floating(x: CGFloat(x), y: CGFloat(y), vertical: parts[2] == "v")
    }
}

struct SavedArea {
    var displayID: UInt32
    var rect: NSRect
    var presetID: String?
}

enum Prefs {
    private static let d = UserDefaults.standard

    static func registerDefaults() {
        d.register(defaults: [
            "hotKeyCode": kVK_ANSI_9,
            "hotKeyModifiers": Int(NSEvent.ModifierFlags([.command, .shift]).rawValue),
            "format": SaveFormat.png.rawValue,
            "jpegQuality": 90,
            "rememberArea": true,
            "strokeWidth": 3.0,
            "colorHex": "FF2D21",
        ])
    }

    static var hotKeyCode: UInt32 {
        get { UInt32(d.integer(forKey: "hotKeyCode")) }
        set { d.set(Int(newValue), forKey: "hotKeyCode") }
    }

    static var hotKeyModifiers: NSEvent.ModifierFlags {
        get { NSEvent.ModifierFlags(rawValue: UInt(d.integer(forKey: "hotKeyModifiers"))) }
        set { d.set(Int(newValue.rawValue), forKey: "hotKeyModifiers") }
    }

    static var format: SaveFormat {
        get { SaveFormat(rawValue: d.string(forKey: "format") ?? "") ?? .png }
        set { d.set(newValue.rawValue, forKey: "format") }
    }

    /// 1...100
    static var jpegQuality: Int {
        get { min(100, max(1, d.integer(forKey: "jpegQuality"))) }
        set { d.set(newValue, forKey: "jpegQuality") }
    }

    static var rememberArea: Bool {
        get { d.bool(forKey: "rememberArea") }
        set { d.set(newValue, forKey: "rememberArea") }
    }

    static var strokeWidth: CGFloat {
        get { min(30, max(1, CGFloat(d.double(forKey: "strokeWidth")))) }
        set { d.set(Double(newValue), forKey: "strokeWidth") }
    }

    static var color: NSColor {
        get { NSColor(hex: d.string(forKey: "colorHex") ?? "FF2D21") ?? .systemRed }
        set { d.set(newValue.hexString, forKey: "colorHex") }
    }

    static var lineStyle: LineStyle {
        get { LineStyle(rawValue: d.string(forKey: "lineStyle") ?? "") ?? .solid }
        set { d.set(newValue.rawValue, forKey: "lineStyle") }
    }

    static var effect: Effect {
        get { Effect(rawValue: d.string(forKey: "effect") ?? "") ?? .none }
        set { d.set(newValue.rawValue, forKey: "effect") }
    }

    static let defaultToolsBarPlacement = BarPlacement.docked(.right)
    static let defaultActionsBarPlacement = BarPlacement.docked(.bottom)

    /// The drawing-tools bar.
    static var toolsBarPlacement: BarPlacement {
        get { BarPlacement(stored: d.string(forKey: "toolsBarPlacement") ?? "") ?? defaultToolsBarPlacement }
        set { d.set(newValue.stored, forKey: "toolsBarPlacement") }
    }

    /// The Print, Copy, Save, Close bar.
    static var actionsBarPlacement: BarPlacement {
        get { BarPlacement(stored: d.string(forKey: "actionsBarPlacement") ?? "") ?? defaultActionsBarPlacement }
        set { d.set(newValue.stored, forKey: "actionsBarPlacement") }
    }

    static var lastSaveDirectory: URL? {
        get { d.url(forKey: "lastSaveDirectory") }
        set { d.set(newValue, forKey: "lastSaveDirectory") }
    }

    static var askedForScreenAccess: Bool {
        get { d.bool(forKey: "askedForScreenAccess") }
        set { d.set(newValue, forKey: "askedForScreenAccess") }
    }

    static var lastArea: SavedArea? {
        get {
            guard let dict = d.dictionary(forKey: "lastArea"),
                  let id = dict["display"] as? Int,
                  let x = dict["x"] as? Double, let y = dict["y"] as? Double,
                  let w = dict["w"] as? Double, let h = dict["h"] as? Double else { return nil }
            return SavedArea(displayID: UInt32(id), rect: NSRect(x: x, y: y, width: w, height: h),
                             presetID: dict["preset"] as? String)
        }
        set {
            guard let a = newValue else { d.removeObject(forKey: "lastArea"); return }
            var dict: [String: Any] = [
                "display": Int(a.displayID),
                "x": Double(a.rect.minX), "y": Double(a.rect.minY),
                "w": Double(a.rect.width), "h": Double(a.rect.height),
            ]
            if let p = a.presetID { dict["preset"] = p }
            d.set(dict, forKey: "lastArea")
        }
    }
}

extension NSColor {
    convenience init?(hex: String) {
        guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    var hexString: String {
        guard let c = usingColorSpace(.sRGB) else { return "FF2D21" }
        return String(format: "%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}
