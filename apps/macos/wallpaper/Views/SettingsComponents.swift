import SwiftUI

// SettingsSection：共享的设置分组标题，内容区使用留白而非大块玻璃材质。
struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).foregroundStyle(.primary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// SettingsGroup：一组设置共用轻背景和细边框，不叠加阴影或嵌套玻璃。
struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.primary.opacity(0.07), lineWidth: 1))
    }
}

// SettingsRow：标签位于左侧，值或控件统一右对齐，窄窗口时允许标签自然换行。
struct SettingsRow<Control: View>: View {
    let title: String
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 16) {
            Text(title).foregroundStyle(.primary)
            Spacer(minLength: 12)
            control
        }
        .frame(minHeight: 28)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

// SettingsDivider：分隔线与设置行文字共享左右间距。
struct SettingsDivider: View {
    var body: some View { Divider().padding(.horizontal, 16) }
}
