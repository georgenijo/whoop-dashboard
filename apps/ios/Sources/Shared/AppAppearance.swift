import SwiftUI
import UIKit

enum AppAppearance {
    static func configure() {
        configureNavigationBar()
        configureTabBar()
        configureTable()
        // The bar's title font is sized when the appearance is made, so it
        // is made again when the text size changes.
        sizeObserver = NotificationCenter.default.addObserver(
            forName: UIContentSizeCategory.didChangeNotification, object: nil, queue: .main
        ) { _ in configureNavigationBar() }
    }

    private static var sizeObserver: NSObjectProtocol?

    /// A large title's size at the default text size, and the most it grows
    /// to: about one and a half times, as the page-title role does, so a
    /// one-word title still fits a phone's width at the largest sizes.
    static let largeTitleSize: CGFloat = 34
    static let largeTitleMaximumSize: CGFloat = 52

    /// The system-drawn large title's font: SF Pro Rounded bold, following
    /// Dynamic Type like the titles the app draws itself.
    static func largeTitleFont(compatibleWith traits: UITraitCollection? = nil) -> UIFont {
        let base = UIFont.systemFont(ofSize: largeTitleSize, weight: .bold)
        let rounded = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: largeTitleSize) } ?? base
        return UIFontMetrics(forTextStyle: .largeTitle)
            .scaledFont(for: rounded, maximumPointSize: largeTitleMaximumSize, compatibleWith: traits)
    }

    private static func configureNavigationBar() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundColor = .clear
        appearance.shadowColor = .clear

        let titleColor = UIColor(Theme.Palette.fg0)
        // Page titles are SF Pro Rounded bold and follow the text size; the
        // inline title is SF Pro at the bar's fixed size, as the system's is.
        let largeFont = largeTitleFont()
        let inlineFont = UIFont.systemFont(ofSize: 17, weight: .semibold)

        appearance.titleTextAttributes = [
            .foregroundColor: titleColor,
            .font: inlineFont,
        ]
        appearance.largeTitleTextAttributes = [
            .foregroundColor: titleColor,
            .font: largeFont,
        ]

        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
        UINavigationBar.appearance().compactAppearance = appearance
        UINavigationBar.appearance().tintColor = UIColor(Theme.Palette.accent)
    }

    private static func configureTabBar() {
        // The tab bar and side rail are system chrome: Liquid Glass, no
        // custom fill or hairline.
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()

        // Only the label font is set. The glass picks light or dark glyphs
        // from what lies beneath it, so labels stay legible over a landform's
        // fill; a fixed icon or title color would pin them white on green.
        let labelFont = UIFont.systemFont(ofSize: 10, weight: .semibold)
        for state in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            state.normal.titleTextAttributes = [.font: labelFont]
            state.selected.titleTextAttributes = [.font: labelFont]
        }

        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
        UITabBar.appearance().tintColor = UIColor(Theme.Palette.accent)
    }

    private static func configureTable() {
        UITableView.appearance().backgroundColor = .clear
        UICollectionView.appearance().backgroundColor = .clear
    }
}
