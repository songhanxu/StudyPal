import SwiftUI

extension Color {
    static let wechat = Color(red: 7 / 255, green: 193 / 255, blue: 96 / 255)
    static let wechatInk = Color(UIColor {
        $0.userInterfaceStyle == .dark
            ? UIColor(red: 7 / 255, green: 193 / 255, blue: 96 / 255, alpha: 1)
            : UIColor(red: 0, green: 117 / 255, blue: 62 / 255, alpha: 1)
    })
    static let alertRed = Color(red: 250 / 255, green: 81 / 255, blue: 81 / 255)
    static let studyBackground = Color(uiColor: .systemGroupedBackground)
    static let studyCard = Color(uiColor: .secondarySystemGroupedBackground)
    static let chatBg = Color(UIColor {
        $0.userInterfaceStyle == .dark
            ? UIColor(red: 17 / 255, green: 17 / 255, blue: 17 / 255, alpha: 1)
            : UIColor(red: 237 / 255, green: 237 / 255, blue: 237 / 255, alpha: 1)
    })
    static let chatCard = Color(UIColor {
        $0.userInterfaceStyle == .dark
            ? UIColor(red: 44 / 255, green: 44 / 255, blue: 46 / 255, alpha: 1)
            : .white
    })
}

extension View {
    func studyCard() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.studyCard, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct ActionButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 28)
            .padding(12)
            .foregroundStyle(Color.black.opacity(0.82))
            .background(Color.wechat.opacity(configuration.isPressed ? 0.7 : 1), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct IconTile: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.wechatInk)
            .frame(width: 38, height: 38)
            .background(Color.wechat.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
    }
}
