import SwiftUI
import UIKit

enum AppAppearance {
    static func configure() {
        configureNavigationBar()
        configureTabBar()
        configureTable()
    }

    private static func configureNavigationBar() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundColor = .clear
        appearance.shadowColor = .clear

        let titleColor = UIColor(Theme.Palette.fg0)
        // Page titles are SF Pro Rounded bold; the inline title is SF Pro.
        let rounded = UIFont.systemFont(ofSize: 34, weight: .bold).fontDescriptor.withDesign(.rounded)
        let largeFont = rounded.map { UIFont(descriptor: $0, size: 34) } ?? UIFont.systemFont(ofSize: 34, weight: .bold)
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
