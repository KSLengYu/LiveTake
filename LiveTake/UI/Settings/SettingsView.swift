import SwiftUI
import PhotosUI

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
                    Picker("相册设备图标样式", selection: $appState.deviceIconStyle) {
                        ForEach(DeviceIconStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }

                    HStack(spacing: 12) {
                        DeviceBadgeView(
                            device: CameraDeviceCatalog.normalize(make: "Apple", model: "iPhone 18 Pro Max"),
                            style: appState.deviceIconStyle,
                            size: 44
                        )
                        DeviceBadgeView(
                            device: CameraDeviceCatalog.normalize(make: "DJI", model: "DJI004"),
                            style: appState.deviceIconStyle,
                            size: 44
                        )
                        DeviceBadgeView(
                            device: CameraDeviceCatalog.normalize(make: "SONY", model: "ILCE-7M4"),
                            style: appState.deviceIconStyle,
                            size: 44
                        )
                        Spacer()
                        Text(appState.deviceIconStyle == .brandLogo ? "官方品牌标志" : "官方宣传图")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    NavigationLink {
                        CustomDevicePhotosView(libraryStore: appState.libraryStore)
                    } label: {
                        Label("管理设备宣传图与实拍图", systemImage: "photo.badge.checkmark")
                    }
                } header: {
                    Text("设备图标与产品宣传图")
                } footer: {
                    Text("“品牌标志”与“产品宣传图”均会自动联网拉取官方真实商标或单机白底产品图并本地缓存；也可一键换一张或从相册自选替换。")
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

private struct CustomDevicePhotosView: View {
    @ObservedObject var libraryStore: PhotoLibraryStore
    @ObservedObject private var customStore = CustomDeviceImageStore.shared
    @ObservedObject private var productStore = DeviceProductPhotoService.shared

    @State private var pickingDeviceName: String?
    @State private var showPicker = false
    @State private var pickedItem: PhotosPickerItem?
    @State private var customInputName = ""
    @State private var cyclingDeviceName: String?
    @State private var manualDeviceNames: [String] = [
        "iPhone 18 Pro Max",
        "iPhone 16 Plus",
        "DJI Osmo Action 5 Pro"
    ]

    private var deviceList: [NormalizedCameraDevice] {
        var seen: Set<String> = []
        var list: [NormalizedCameraDevice] = []
        for bucket in libraryStore.deviceBuckets where !bucket.device.isUnknown {
            if seen.insert(bucket.device.displayName).inserted {
                list.append(bucket.device)
            }
        }
        for name in manualDeviceNames where !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if seen.insert(name).inserted {
                list.append(CameraDeviceCatalog.normalize(make: nil, model: name))
            }
        }
        return list
    }

    var body: some View {
        let _ = customStore.revision
        let _ = productStore.revision
        List {
            Section {
                HStack(spacing: 8) {
                    TextField("手动添加机型名称（如 iPhone 18 Pro Max）", text: $customInputName)
                        .textInputAutocapitalization(.never)
                    Button("添加") {
                        let trimmed = customInputName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        if !manualDeviceNames.contains(trimmed) {
                            manualDeviceNames.insert(trimmed, at: 0)
                        }
                        customInputName = ""
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(customInputName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } header: {
                Text("添加未扫描到的机型")
            }

            Section {
                ForEach(deviceList, id: \.displayName) { device in
                    HStack(spacing: 12) {
                        DeviceBadgeView(device: device, style: .deviceAppearance, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.displayName)
                                .font(.subheadline.weight(.medium))
                            Text(statusText(for: device))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if customStore.hasCustomImage(for: device.displayName) {
                            Button("恢复自动", role: .destructive) {
                                customStore.removeImage(for: device.displayName)
                            }
                            .font(.caption)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        } else if device.allowOnlineProductLookup {
                            Button {
                                cyclingDeviceName = device.displayName
                                Task {
                                    await productStore.cycleVariant(for: device)
                                    cyclingDeviceName = nil
                                }
                            } label: {
                                if cyclingDeviceName == device.displayName {
                                    ProgressView()
                                        .controlSize(.mini)
                                } else if device.allowOnlineProductLookup {
                                    Text("换一张")
                                }
                            }
                            .font(.caption)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(cyclingDeviceName != nil)
                        }
                        Button(customStore.hasCustomImage(for: device.displayName) ? "自选" : "自选") {
                            pickingDeviceName = device.displayName
                            pickedItem = nil
                            showPicker = true
                        }
                        .font(.caption)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("设备宣传图列表（切换到“产品宣传图”时生效）")
            } footer: {
                Text("未手动自选时会自动联网抓取白底产品宣传图并永久缓存在本机；如某款机型抓到的角度不满意，可点“换一张”或“自选”相册里的图。")
            }

            Section {
                Button("清空已缓存的宣传图与品牌标志", role: .destructive) {
                    productStore.clearCache()
                    DeviceBrandLogoService.shared.clearCache()
                }
            }
        }
        .navigationTitle("设备宣传图管理")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if libraryStore.deviceBuckets.isEmpty {
                libraryStore.startDeviceIndexingIfNeeded()
            }
        }
        .photosPicker(isPresented: $showPicker, selection: $pickedItem, matching: .images)
        .onChange(of: pickedItem) { _, newItem in
            guard let newItem, let targetName = pickingDeviceName else { return }
            pickedItem = nil
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let img = UIImage(data: data) {
                    customStore.setImage(img, for: targetName)
                }
            }
        }
    }

    private func statusText(for device: NormalizedCameraDevice) -> String {
        if customStore.hasCustomImage(for: device.displayName) {
            return "已使用自选实拍图"
        }
        if !device.allowOnlineProductLookup {
            return "仅显示品牌标志（可点自选配图）"
        }
        if productStore.cachedImage(for: device) != nil {
            return "已缓存官方宣传图"
        }
        return "联网自动匹配中…"
    }
}
