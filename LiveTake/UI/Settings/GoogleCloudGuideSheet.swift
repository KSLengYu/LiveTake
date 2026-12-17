import SwiftUI

struct GoogleCloudGuideSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("准备 iOS OAuth 客户端 ID") {
                    Text("打开 Google Cloud Console，新建或选择一个项目（免费额度即可，无需绑卡）。")
                    Text("在「API 和服务 → 库」中搜索并启用 Google Photos Picker API。")
                    Text("在「OAuth 同意屏幕」选择 External，并将你自己的 Google 账号添加为测试用户（Test Users）。")
                    Text("前往「凭据 → 创建凭据 → OAuth 客户端 ID」，应用类型选 iOS，Bundle ID 填写 com.KSLengYu.LiveTake。")
                    Text("复制生成的 Client ID（形如 123456-xxx.apps.googleusercontent.com），粘贴回 LiveTake 设置页即可连接。")
                }

                Section("如何保留 100% 原始 GPS 定位") {
                    Text("Google 官方 Picker API 出于隐私策略会在下载流中剥离 GPS 经纬度，仅保留相机型号、焦距、光圈、快门、ISO 与拍摄时间。")
                    Text("如果你需要把带有 GPS 坐标的实况照片完整存回 iPhone 相册，请在 Safari 打开 photos.google.com 勾选照片点下载（得到 .zip），或使用 Google Photos iOS「分享 → 存储到文件」，再通过 LiveTake 的“导入”标签页一键入库。")
                }
            }
            .navigationTitle("配置说明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
    }
}
