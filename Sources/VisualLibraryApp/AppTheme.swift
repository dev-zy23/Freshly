// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 dev-zy23
// See LICENSE for terms and NOTICE for the project license statement.

import AppKit
import SwiftUI

enum AppTheme {
    static let nsAccent = NSColor(srgbRed: 22 / 255, green: 119 / 255, blue: 240 / 255, alpha: 1)
    static let nsCanvas = NSColor.white
    static let nsBorder = NSColor(srgbRed: 230 / 255, green: 234 / 255, blue: 240 / 255, alpha: 1)
    static let nsSubtle = NSColor(srgbRed: 247 / 255, green: 249 / 255, blue: 252 / 255, alpha: 1)
    static let accent = Color(nsColor: nsAccent)
    static let action = Color(red: 15 / 255, green: 109 / 255, blue: 224 / 255)
    static let canvas = Color.white
    static let sidebar = Color(red: 250 / 255, green: 251 / 255, blue: 253 / 255)
    static let text = Color(red: 38 / 255, green: 46 / 255, blue: 57 / 255)
    static let secondary = Color(red: 107 / 255, green: 115 / 255, blue: 126 / 255)
    static let border = Color(nsColor: nsBorder)
    static let subtle = Color(nsColor: nsSubtle)
}

enum InterfaceTypeface: String, CaseIterable, Identifiable {
    case pingfang, songti, kaiti
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pingfang: return "苹方"
        case .songti: return "宋体"
        case .kaiti: return "楷体"
        }
    }
}

enum Typography {
    static var currentTypeface: InterfaceTypeface {
        InterfaceTypeface(rawValue: UserDefaults.standard.string(forKey: "interfaceTypeface") ?? "") ?? .pingfang
    }

    static func font(_ size: CGFloat, weight: Font.Weight = .regular, typeface: InterfaceTypeface? = nil) -> Font {
        let nativeWeight: NSFont.Weight
        switch weight {
        case .black, .heavy, .bold: nativeWeight = .bold
        case .semibold: nativeWeight = .semibold
        case .medium: nativeWeight = .medium
        case .light, .thin, .ultraLight: nativeWeight = .light
        default: nativeWeight = .regular
        }
        let native = nsFont(size, weight: nativeWeight, typeface: typeface)
        return .custom(native.fontName, fixedSize: size)
    }

    static func nsFont(_ size: CGFloat, weight: NSFont.Weight = .regular, typeface: InterfaceTypeface? = nil) -> NSFont {
        let face = typeface ?? currentTypeface
        let strong = weight.rawValue >= NSFont.Weight.semibold.rawValue
        let name: String
        switch face {
        case .pingfang:
            let suffix = strong ? "Semibold" : weight.rawValue >= NSFont.Weight.medium.rawValue ? "Medium" : "Regular"
            name = "PingFangSC-\(suffix)"
        case .songti: name = "STSongti-SC-\(strong ? "Bold" : "Regular")"
        case .kaiti: name = "STKaitiSC-\(strong ? "Bold" : "Regular")"
        }
        return NSFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: weight)
    }
}

struct PrimaryActionButton: ButtonStyle {
    var typeface = Typography.currentTypeface
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typography.font(14, weight: .medium, typeface: typeface))
            .foregroundStyle(.white)
            .padding(.horizontal, 17).padding(.vertical, 10)
            .background(configuration.isPressed ? AppTheme.action : hovered ? AppTheme.accent : AppTheme.action, in: RoundedRectangle(cornerRadius: 9))
            .shadow(color: AppTheme.accent.opacity(hovered ? 0.18 : 0.09), radius: hovered ? 6 : 3, x: 0, y: 2)
            .opacity(enabled ? 1 : 0.4)
            .contentShape(RoundedRectangle(cornerRadius: 9))
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: hovered)
    }
}

struct SecondaryActionButton: ButtonStyle {
    var typeface = Typography.currentTypeface
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typography.font(14, typeface: typeface))
            .foregroundStyle(AppTheme.text)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(configuration.isPressed || hovered ? AppTheme.subtle : .white, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(hovered ? AppTheme.accent.opacity(0.28) : AppTheme.border, lineWidth: 1))
            .opacity(enabled ? 1 : 0.4)
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: hovered)
    }
}
