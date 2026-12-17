import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct ImportHubView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showGoogleGuide = false

    var body: some View {
        NavigationStack {
            List {
                if appState.isImporting {
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("正在处理并写入相册…")
                                .font(.subheadline)
                            Spacer()
                            Button("立即停止", role: .destructive) {
                                appState.cancelOngoingImport()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }

                if let banner = appState.statusBannerMessage {
                    Section {
                        Label(banner, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(DesignTokens.verifiedGreen)
                    }
                }

                if let error = appState.errorMessage {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(DesignTokens.errorRed)
                    }
                }

                Section {
                    if appState.googleClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            appState.selectedTab = .settings
                        } label: {
                            Label("配置 Google Client ID 以直连", systemImage: "key.horizontal")
                        }
                    } else if let activeSession = appState.activePickerSession {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("等待 Google Photos 选图完成", systemImage: "hourglass")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.accentColor)
                            Text("在浏览器或 Google Photos 完成选图后，切回本 App 会自动开始下载。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)

                        Button {
                            appState.checkActivePickerSessionIfNeeded(manualTrigger: true)
                        } label: {
                            Label("我已选好，立即拉取", systemImage: "arrow.down.circle.fill")
                        }
                        .disabled(appState.isImporting)

                        Button {
                            appState.openActivePickerURL()
                        } label: {
                            Label("再次打开选图页面", systemImage: "safari")
                        }

                        if let uri = activeSession.pickerUri {
                            Button {
                                UIPasteboard.general.string = uri
                                appState.statusBannerMessage = "已复制选图链接，可粘贴到任意浏览器打开"
                            } label: {
                                Label("复制选图链接", systemImage: "doc.on.doc")
                            }
                        }

                        Button(role: .destructive) {
                            appState.cancelActivePickerSession()
                        } label: {
                            Label("取消本次选图", systemImage: "xmark.circle")
                        }
                    } else {
                        Button {
                            Task { await appState.startGooglePickerFlow() }
                        } label: {
                            HStack {
                                Label(
                                    appState.isGoogleSignedIn ? "从 Google Photos 选图" : "登录并选择 Google 照片",
                                    systemImage: "cloud.fill"
                                )
                                Spacer()
                                if appState.isImporting {
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(appState.isImporting)
                    }

                    Button {
                        showGoogleGuide = true
                    } label: {
                        Label("查看 Google Cloud 免费凭据配置", systemImage: "questionmark.circle")
                    }
                    .sheet(isPresented: $showGoogleGuide) {
                        GoogleCloudGuideSheet()
                    }
                } header: {
                    Text("Google Photos 直连")
                } footer: {
                    Text("通过官方 Picker API 拉取原图 (=d) 与实况视频流 (=dv)，保留相机参数与拍摄时间；Google 官方接口会剥离 GPS 定位，如需 100% 保留 GPS 请使用下方无损文件导入。")
                }

                Section {
                    Button {
                        DocumentPickerPresenter.shared.presentFilePicker { urls in
                            appState.importLocalURLs(urls)
                        }
                    } label: {
                        HStack {
                            Label("选取 ZIP 压缩包或照片视频", systemImage: "doc.badge.plus")
                            Spacer()
                            if appState.isScanningFiles {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(appState.isImporting || appState.isScanningFiles)

                    Button {
                        appState.openGooglePhotosWeb()
                    } label: {
                        Label("打开 Google Photos 网页版下载", systemImage: "safari")
                    }
                } header: {
                    Text("无损文件与实况导入（保留 GPS）")
                } footer: {
                    Text("仅导入你勾选的 .zip 压缩包或成对的 JPG + MOV 文件；选完后会先弹出预览列表由你确认，不会自动写入整目录。")
                }

                if !appState.tasks.isEmpty {
                    Section {
                        ForEach(appState.tasks) { record in
                            if let assetID = record.savedAssetIdentifier, record.status == .completed {
                                Button {
                                    appState.openSavedAssetInLibrary(localIdentifier: assetID)
                                } label: {
                                    ImportTaskRow(record: record)
                                }
                                .buttonStyle(.plain)
                            } else {
                                ImportTaskRow(record: record)
                            }
                        }
                    } header: {
                        HStack {
                            Text("导入记录")
                            Spacer()
                            if appState.tasks.contains(where: { $0.status == .completed || $0.status == .failed }) {
                                Button("清除已完成") {
                                    appState.clearCompletedHistory()
                                }
                                .font(.caption)
                                .textCase(nil)
                            }
                        }
                    }
                }
            }
            .navigationTitle("导入")
            .navigationBarTitleDisplayMode(.large)
            .sheet(item: $appState.pendingImportBatch) { batch in
                PendingImportConfirmSheet(batch: batch)
                    .environmentObject(appState)
                    .interactiveDismissDisabled()
            }
        }
    }
}

private struct PendingImportConfirmSheet: View {
    @EnvironmentObject private var appState: AppState
    let batch: PendingLocalImportBatch

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text("共识别 \(batch.items.count) 项，已选 \(batch.selectedCount) 项")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(batch.selectedCount == batch.items.count ? "全不选" : "全选") {
                            appState.setAllPendingSelections(batch.selectedCount != batch.items.count)
                        }
                        .font(.subheadline)
                    }
                }

                Section("确认要写入系统相册的项目") {
                    ForEach(batch.items) { item in
                        Button {
                            appState.togglePendingSelection(id: item.id)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(item.isSelected ? Color.accentColor : Color.secondary)
                                    .font(.title3)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.unit.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text(item.kindLabel)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("确认导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", role: .cancel) {
                        appState.cancelPendingImport()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("写入相册 (\(batch.selectedCount))") {
                        appState.confirmPendingImport()
                    }
                    .disabled(batch.selectedCount == 0)
                }
            }
        }
    }
}
