import SwiftUI

/// 图库根地址在确认后才生效，窄窗将操作按钮换到下一行。
struct YunYuCatalogSettingsSection: View {
    let configuration: YunYuCatalogConfiguration
    @Binding var draft: String
    @State private var invalid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("服务器地址")
            ViewThatFits(in: .horizontal) {
                HStack { address.frame(minWidth: 310); actions }
                VStack(alignment: .trailing, spacing: 10) { address; HStack { actions } }
            }
            if invalid {
                Text("请输入有效的图库根地址，例如 https://example.com")
                    .font(.callout).foregroundStyle(.red)
            }
        }
    }

    private var address: some View {
        TextField("图库服务器地址", text: $draft, prompt: Text(verbatim: "https://example.com"))
            .labelsHidden()
            .multilineTextAlignment(.leading)
            .textFieldStyle(.roundedBorder)
            .disableAutocorrection(true)
            .onChange(of: draft) { invalid = false }
            .onSubmit { save(draft) }
    }

    @ViewBuilder private var actions: some View {
        Button("恢复默认") { save(YunYuCatalogConfiguration.production.absoluteString) }
            .disabled(draft == YunYuCatalogConfiguration.production.absoluteString && draft == configuration.service.source)
        Button("保存") { save(draft) }
            .buttonStyle(.borderedProminent)
            .disabled(draft == configuration.service.source)
    }

    /// 校验失败时保留用户输入，生效地址仍指向上次保存的服务。
    private func save(_ value: String) {
        do {
            try configuration.save(value)
            draft = configuration.service.source
            invalid = false
        } catch {
            invalid = true
        }
    }
}
