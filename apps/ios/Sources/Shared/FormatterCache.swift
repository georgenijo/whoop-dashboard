import Foundation
import SwiftUI
import UIKit

/// Thread-safe cache of `DateFormatter`s keyed by `(template, locale, calendar, timeZone)`.
/// Creating a `DateFormatter` and compiling a localized template costs ~350 µs each;
/// reusing a cached instance brings formatting down to ~2 µs.
enum LocalizedDateFormatterCache {
    private struct Key: Hashable {
        let template: String
        let localeId: String
        let calendarId: Calendar.Identifier
        let timeZoneId: String
        let firstWeekday: Int
    }

    private static let lock = NSLock()
    private static var cache: [Key: DateFormatter] = [:]

    static func string(from date: Date, template: String, calendar: Calendar, locale: Locale) -> String {
        let key = Key(
            template: template,
            localeId: locale.identifier,
            calendarId: calendar.identifier,
            timeZoneId: calendar.timeZone.identifier,
            firstWeekday: calendar.firstWeekday
        )
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[key] {
            return cached.string(from: date)
        }
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate(template)
        if cache.count > 128 { cache.removeAll(keepingCapacity: true) }
        cache[key] = f
        return f.string(from: date)
    }
}

/// Thread-safe cache of `NumberFormatter`s keyed by `(digits, grouping, locale)`.
enum LocalizedNumberFormatterCache {
    private struct Key: Hashable {
        let minDigits: Int
        let maxDigits: Int
        let grouping: Bool
        let localeId: String
    }

    private static let lock = NSLock()
    private static var cache: [Key: NumberFormatter] = [:]

    static func string(from value: Double, minDigits: Int, maxDigits: Int, grouping: Bool = true, locale: Locale) -> String {
        let key = Key(minDigits: minDigits, maxDigits: maxDigits, grouping: grouping, localeId: locale.identifier)
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[key] {
            return cached.string(from: NSNumber(value: value)) ?? String(value)
        }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = locale
        f.usesGroupingSeparator = grouping
        f.minimumFractionDigits = minDigits
        f.maximumFractionDigits = maxDigits
        if cache.count > 64 { cache.removeAll(keepingCapacity: true) }
        cache[key] = f
        return f.string(from: NSNumber(value: value)) ?? String(value)
    }
}

/// Thread-safe shared ISO-8601 formatters (with and without fractional seconds).
enum ISO8601Cache {
    private static let lock = NSLock()
    private static let withFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static var parseCache: [String: Date] = [:]

    static func parse(_ iso: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        if let hit = parseCache[iso] { return hit }
        let primary = iso.contains(".") ? withFractional : plain
        let fallback = iso.contains(".") ? plain : withFractional
        guard let date = primary.date(from: iso) ?? fallback.date(from: iso) else { return nil }
        if parseCache.count >= 256 { parseCache.removeAll(keepingCapacity: true) }
        parseCache[iso] = date
        return date
    }

    static func string(from date: Date, fractionalSeconds: Bool = false) -> String {
        lock.lock()
        defer { lock.unlock() }
        return (fractionalSeconds ? withFractional : plain).string(from: date)
    }
}

/// Thread-safe cache for Dynamic Type font metrics, rounded UIFonts, and string
/// widths used repeatedly during SwiftUI layout and scroll passes.
enum FontMetricsCache {
    private struct ScaledSizeKey: Hashable {
        let roleId: Int
        let heroSizeBits: UInt64
        let dynamicType: DynamicTypeSize
        let density: Theme.Density
    }

    private struct UIFontKey: Hashable {
        let sizeBits: UInt64
        let weightRaw: CGFloat
        let rounded: Bool
        let monospacedDigits: Bool
    }

    private struct ExtraLeadingKey: Hashable {
        let roleId: Int
        let heroSizeBits: UInt64
        let dynamicType: DynamicTypeSize
        let density: Theme.Density
    }

    private struct LabelSizeKey: Hashable {
        let text: String
        let dynamicType: DynamicTypeSize
        let density: Theme.Density
    }

    private struct TextStyleScaledKey: Hashable {
        let designSizeBits: UInt64
        let textStyleRaw: String
        let dynamicType: DynamicTypeSize
        let density: Theme.Density
    }

    private static let lock = NSLock()
    private static var scaledSizes: [ScaledSizeKey: CGFloat] = [:]
    private static var uiFonts: [UIFontKey: UIFont] = [:]
    private static var extraLeadings: [ExtraLeadingKey: CGFloat] = [:]
    private static var chartLabelSizes: [LabelSizeKey: CGSize] = [:]
    private static var textStyleScaled: [TextStyleScaledKey: CGFloat] = [:]

    private static func roleKeyParts(_ role: Theme.TypeRole) -> (Int, UInt64) {
        switch role {
        case .pageTitle: return (0, 0)
        case .date: return (1, 0)
        case .heroFigure(let s): return (2, Double(s).bitPattern)
        case .heroCaption: return (3, 0)
        case .rowFigure: return (4, 0)
        case .rowUnit: return (5, 0)
        case .rowLabel: return (6, 0)
        case .rowNote: return (7, 0)
        case .chartLabel: return (8, 0)
        case .statusLine: return (9, 0)
        case .capsule: return (10, 0)
        case .link: return (11, 0)
        case .value: return (12, 0)
        case .sectionLabel: return (13, 0)
        case .weekHeading: return (14, 0)
        case .cellLabel: return (15, 0)
        case .cellNote: return (16, 0)
        }
    }

    static func scaledSize(for role: Theme.TypeRole, dynamicTypeSize: DynamicTypeSize, density: Theme.Density) -> CGFloat {
        let (id, heroBits) = roleKeyParts(role)
        let key = ScaledSizeKey(roleId: id, heroSizeBits: heroBits, dynamicType: dynamicTypeSize, density: density)
        lock.lock()
        if let hit = scaledSizes[key] { lock.unlock(); return hit }
        lock.unlock()

        let effective: DynamicTypeSize
        if case .heroFigure = role { effective = min(dynamicTypeSize, .xLarge) } else { effective = dynamicTypeSize }
        let value = UIFontMetrics(forTextStyle: role.textStyle)
            .scaledValue(for: role.designSize(density),
                         compatibleWith: UITraitCollection(preferredContentSizeCategory: effective.uiCategory))
        lock.lock()
        if scaledSizes.count > 512 { scaledSizes.removeAll(keepingCapacity: true) }
        scaledSizes[key] = value
        lock.unlock()
        return value
    }

    static func uiFont(pointSize: CGFloat, weight: UIFont.Weight, rounded: Bool, monospacedDigits: Bool = false) -> UIFont {
        let key = UIFontKey(sizeBits: Double(pointSize).bitPattern, weightRaw: weight.rawValue,
                            rounded: rounded, monospacedDigits: monospacedDigits)
        lock.lock()
        if let hit = uiFonts[key] { lock.unlock(); return hit }
        lock.unlock()

        let base = monospacedDigits
            ? UIFont.monospacedDigitSystemFont(ofSize: pointSize, weight: weight)
            : UIFont.systemFont(ofSize: pointSize, weight: weight)
        let font: UIFont
        if rounded, let descriptor = base.fontDescriptor.withDesign(.rounded) {
            font = UIFont(descriptor: descriptor, size: pointSize)
        } else {
            font = base
        }
        lock.lock()
        if uiFonts.count > 256 { uiFonts.removeAll(keepingCapacity: true) }
        uiFonts[key] = font
        lock.unlock()
        return font
    }

    static func extraLeading(for role: Theme.TypeRole, dynamicTypeSize: DynamicTypeSize, density: Theme.Density) -> CGFloat {
        guard let lineHeight = role.lineHeight else { return 0 }
        let (id, heroBits) = roleKeyParts(role)
        let key = ExtraLeadingKey(roleId: id, heroSizeBits: heroBits, dynamicType: dynamicTypeSize, density: density)
        lock.lock()
        if let hit = extraLeadings[key] { lock.unlock(); return hit }
        lock.unlock()

        let pointSize = scaledSize(for: role, dynamicTypeSize: dynamicTypeSize, density: density)
        let target = (lineHeight * pointSize / role.size).rounded()
        let result = max(0, target - role.uiFont(pointSize: pointSize).lineHeight)
        lock.lock()
        if extraLeadings.count > 512 { extraLeadings.removeAll(keepingCapacity: true) }
        extraLeadings[key] = result
        lock.unlock()
        return result
    }

    static func chartLabelSize(_ text: String, dynamicTypeSize: DynamicTypeSize, density: Theme.Density) -> CGSize {
        let key = LabelSizeKey(text: text, dynamicType: dynamicTypeSize, density: density)
        lock.lock()
        if let hit = chartLabelSizes[key] { lock.unlock(); return hit }
        lock.unlock()

        let role = Theme.TypeRole.chartLabel
        let font = role.uiFont(pointSize: scaledSize(for: role, dynamicTypeSize: dynamicTypeSize, density: density))
        let size = CGSize(width: ceil((text as NSString).size(withAttributes: [.font: font]).width),
                          height: ceil(font.lineHeight))
        lock.lock()
        if chartLabelSizes.count > 512 { chartLabelSizes.removeAll(keepingCapacity: true) }
        chartLabelSizes[key] = size
        lock.unlock()
        return size
    }

    static func scaledValue(_ designSize: CGFloat, textStyle: UIFont.TextStyle,
                            dynamicTypeSize: DynamicTypeSize, density: Theme.Density) -> CGFloat {
        let key = TextStyleScaledKey(designSizeBits: Double(designSize).bitPattern, textStyleRaw: textStyle.rawValue,
                                     dynamicType: dynamicTypeSize, density: density)
        lock.lock()
        if let hit = textStyleScaled[key] { lock.unlock(); return hit }
        lock.unlock()

        let value = UIFontMetrics(forTextStyle: textStyle).scaledValue(
            for: density.size(designSize),
            compatibleWith: UITraitCollection(preferredContentSizeCategory: dynamicTypeSize.uiCategory))
        lock.lock()
        if textStyleScaled.count > 256 { textStyleScaled.removeAll(keepingCapacity: true) }
        textStyleScaled[key] = value
        lock.unlock()
        return value
    }
}
