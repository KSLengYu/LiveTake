import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var cacheSizeText: String = "0 KB"
    @State private var showGuide = false
    @State private var cleanedMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("iOS OAuth Client ID", text: $appState.googleClientID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())

                    if appState.isGoogleSignedIn {
                        HStack {
                            Label("已授权 Google Photos Picker", systemImage: "checkmark.seal.fill")
                                .foregroundStyle(DesignTokens.verifiedGreen)
                            Spacer()
                            Button("退出登录", role: .destructive) {
                                appState.signOutGoogle()
                            }
                        }
                    } else {
                        Button {
                            Task { await appState.signInWithGoogle() }
                        } label: {
                            Label("连接 Google 账号", systemImage: "person.crop.circle.badge.checkmark")
                        }
                        .disabled(appState.googleClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    Button {
                        showGuide = true
                    } label: {
                        Label("如何免费申请 Google Client ID", systemImage: "doc.text")
                    }
                } header: {
                    Text("Google Photos 接口凭据")
                } footer: {
                    Text("凭据仅保存在本机。在 Google Cloud Console 启用 Google Photos Picker API 并创建 iOS 类型 OAuth 客户端 ID，即可直连选图下载。")
                }

                Section {
                    Toggle("自动写入系统相册", isOn: $appState.saveToSystemLibrary)
                    Toggle("归档到“LiveTake”相簿", isOn: $appState.archiveToLiveTakeAlbum)
                        .disabled(!appState.saveToSystemLibrary)
                    Toggle("解析 Google Takeout JSON 元数据", isOn: $appState.parseTakeoutJSON)
                } header: {
                    Text("导入与相册行为")
                } footer: {
                    Text("开启 Takeout 解析后，导入压缩包内伴随的 .json 文件时会自动回填原始 GPS 坐标与拍摄时间戳。")
                }

                Section {
                    LabeledContent("安卓 MotionPhoto v2 (Pixel / Android 11+)", value: "支持")
                    LabeledContent("安卓 MicroVideo v1 (早期 Pixel)", value: "支持")
                    LabeledContent("三星 MotionPhoto_Data (自动裁 SEFT)", value: "支持")
                    LabeledContent("小米 / OPPO / vivo 尾附实况", value: "支持")
                    LabeledContent("苹果 Live Photo (HEIC + MOV)", value: "零重编码直通")
                } header: {
                    Text("实况照片兼容格式")
                }

                Section {
                    LabeledContent("令牌存储模式", value: appState.tokenBackend.rawValue)
                    LabeledContent("临时转换缓存", value: cacheSizeText)
                    Button("清理临时缓存") {
                        let freed = appState.clearTemporaryCache()
                        cacheSizeText = appState.currentCacheSizeFormatted()
                        cleanedMessage = "已释放 \(freed)"
                    }
                    if let cleanedMessage {
                        Text(cleanedMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("运行环境与存储")
                } footer: {
                    Text("在 LiveContainer / SideStore 侧载环境若系统钥匙串受限，令牌会自动切换为沙盒受保护文件持久化。")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
            .onAppear {
                cacheSizeText = appState.currentCacheSizeFormatted()
            }
            .sheet(isPresented: $showGuide) {
                GoogleCloudGuideSheet()
            }
        }
    }
}
