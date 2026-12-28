import SwiftUI

// SeasonalMenuBarLabel：复用现有菜单栏位置，只有设置或季节变化时更新静态符号。
struct SeasonalMenuBarLabel: View {
    @State private var service = SeasonalAtmosphereService.shared

    var body: some View {
        Group {
            if service.isEnabled {
                Image(systemName: service.currentSeason.symbol)
                    .renderingMode(.template)
                    .accessibilityLabel("\(AppBrand.displayName) · \(service.currentSeason.desktopTitle)")
            } else {
                Image("MenuBarIcon").renderingMode(.template).accessibilityLabel(AppBrand.displayName)
            }
        }
    }
}
