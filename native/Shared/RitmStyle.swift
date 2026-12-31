import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum RitmPalette {
    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        func components(_ hex: UInt32) -> (CGFloat, CGFloat, CGFloat) {
            (CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255, CGFloat(hex & 255) / 255)
        }
        #if os(macOS)
        return Color(nsColor: NSColor(name: nil) { appearance in
            let c = components(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
            return NSColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
        #else
        return Color(uiColor: UIColor { traits in
            let c = components(traits.userInterfaceStyle == .dark ? dark : light)
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
        #endif
    }
    static let canvas = adaptive(0xF8F7F4, 0x181917)
    static let sidebar = adaptive(0xF0EFEA, 0x20211E)
    static let panel = adaptive(0xFFFEFA, 0x232420)
    static let soft = adaptive(0xEEEDE7, 0x30312B)
    static let line = adaptive(0xDFDED7, 0x393B34)
    static let ink = adaptive(0x272624, 0xF1F0E9)
    static let muted = adaptive(0x65645E, 0xAEAFA4)
    static let accent = adaptive(0x654727, 0xF5C9A6)
    static let selected = adaptive(0xEADCCB, 0x48372C)
    static let completed = Color(red: 0.43, green: 0.59, blue: 0.45)

    static let colors: [(String,String)] = [
        ("sage","Шалфей"),("amber","Песок"),("lavender","Лаванда"),
        ("blue","Туман"),("rose","Роза"),("orange","Персик")
    ]
    static let icons: [(String,String)] = [
        ("chat","Разговор"),("walk","Прогулка"),("book","Книга"),("drop","Вода"),
        ("leaf","Лист"),("moon","Сон"),("coffee","Кофе"),("target","Цель")
    ]
    static func color(_ key: String) -> Color {
        switch key {
        case "amber": return adaptive(0x916330,0xDDB077)
        case "lavender": return adaptive(0x766292,0xBCA7E2)
        case "blue": return adaptive(0x4D7592,0x9AC3E0)
        case "rose": return adaptive(0xA55B73,0xD998B0)
        case "orange": return adaptive(0xAE6D43,0xEDB68B)
        default: return adaptive(0x66816A,0xA2C9A7)
        }
    }
    static func symbol(_ key: String) -> String {
        switch key {
        case "chat": return "bubble.left.and.bubble.right"
        case "walk": return "figure.walk"
        case "book": return "book"
        case "drop": return "drop"
        case "moon": return "moon.stars"
        case "coffee": return "cup.and.saucer"
        case "target": return "target"
        default: return "leaf"
        }
    }
}

extension View {
    func ritmCard(padding: CGFloat = 22, radius: CGFloat = 22) -> some View {
        self.padding(padding)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(RitmPalette.panel))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(RitmPalette.line, lineWidth: 1))
    }
}

struct RitmIcon: View {
    var icon: String
    var color: String
    var size: CGFloat = 44
    var body: some View {
        Image(systemName: RitmPalette.symbol(icon))
            .font(.system(size: size * 0.43, weight: .medium))
            .foregroundStyle(RitmPalette.color(color))
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.29, style: .continuous).fill(RitmPalette.color(color).opacity(0.17)))
            .accessibilityHidden(true)
    }
}

struct RitmBrand: View {
    var body: some View {
        HStack(spacing: 9) {
            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<5, id: \.self) { i in
                    let height:CGFloat = [9,17,25,17,9][i]
                    Capsule().fill(Color(red: 0.99, green: 0.77, blue: 0.57)).frame(width: 3.5, height: height)
                }
            }
            .frame(width: 36, height: 36)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.16, green: 0.16, blue: 0.14)))
            Text("Ритм").font(.system(size: 26, weight: .bold, design: .rounded)).tracking(-1.2)
                .foregroundStyle(RitmPalette.ink)
        }
    }
}

struct RitmPrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(RitmPalette.canvas)
            .padding(.horizontal, 17).frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 13).fill(RitmPalette.ink.opacity(configuration.isPressed ? 0.72 : 1)))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}
struct RitmSecondaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(RitmPalette.ink)
            .padding(.horizontal, 12).frame(minHeight: 40)
            .background(RoundedRectangle(cornerRadius: 12).fill(configuration.isPressed ? RitmPalette.soft : RitmPalette.panel))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(RitmPalette.line))
    }
}

@MainActor
struct RitmSidebar: View {
    @ObservedObject var model: RitmModel
    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            RitmBrand().padding(.leading, 3)
            VStack(alignment: .leading, spacing: 6) {
                Text("ПРОСТРАНСТВО").font(.system(size: 10, weight: .semibold)).tracking(1.7)
                    .foregroundStyle(RitmPalette.muted).padding(.horizontal, 11).padding(.bottom, 7)
                nav(.today, "Сегодня", "sun.max")
                nav(.statistics, "Статистика", "chart.bar.xaxis")
                nav(.settings, "Настройки", "slider.horizontal.3")
            }
            Spacer()
            VStack(alignment: .leading, spacing: 7) {
                Divider()
                HStack(spacing: 6) {
                    Circle().fill(RitmPalette.completed).frame(width: 7, height: 7)
                    Text("Личный дневник").font(.caption).foregroundStyle(RitmPalette.muted)
                }
                Button { model.tab = .settings } label: {
                    Label(model.cloudStatus.connected ? "iCloud Drive" : "Связать устройства",
                          systemImage: model.cloudStatus.connected ? "icloud" : "icloud.and.arrow.up")
                        .font(.caption.weight(.medium)).foregroundStyle(RitmPalette.accent)
                }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 19).padding(.vertical, 30)
        .frame(maxHeight: .infinity)
        .background(RitmPalette.sidebar)
    }
    private func nav(_ tab: RitmTab, _ title: String, _ icon: String) -> some View {
        Button { model.tab = tab } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 15, weight: model.tab == tab ? .semibold : .medium))
                .foregroundStyle(model.tab == tab ? RitmPalette.ink : RitmPalette.muted)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 11)
                .frame(height: 46)
                .background(RoundedRectangle(cornerRadius: 12).fill(model.tab == tab ? RitmPalette.panel : Color.clear))
        }.buttonStyle(.plain).accessibilityAddTraits(model.tab == tab ? .isSelected : [])
    }
}

func ritmDateLabel(_ day: String, format: String = "EEEE, d MMMM") -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "ru_RU")
    f.dateFormat = format
    let s = f.string(from: RitmCalendar.from(day))
    return s.prefix(1).uppercased() + s.dropFirst()
}
