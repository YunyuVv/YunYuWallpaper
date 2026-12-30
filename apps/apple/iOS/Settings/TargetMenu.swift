import SwiftUI

/// 来源选择明确区分本机与桌面，空列表也允许手动切换。
struct TargetMenu: View {
    @Environment(MobileGallery.self) private var gallery

    var body: some View {
        Menu {
            ForEach([gallery.native, gallery.desktop], id: \.target) { service in
                Button {
                    gallery.choose(service)
                } label: {
                    Label(service.target.label + "壁纸",
                          systemImage: gallery.service === service ? "checkmark" : service.target.icon)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: gallery.service.target.icon)
                Text(gallery.service.target.label)
                Image(systemName: "chevron.down").font(.caption2.bold())
            }.font(.subheadline.weight(.medium))
        }
        .accessibilityIdentifier("gallery.target")
    }
}
