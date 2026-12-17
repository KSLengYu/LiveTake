import SwiftUI
import Photos
import PhotosUI
import MapKit

struct MetadataEditorView: View {
    @EnvironmentObject private var appState: AppState

    @State private var pickedPhotoItem: PhotosPickerItem?
    @State private var sourceImageData: Data?
    @State private var sourceFilename: String = ""
    @State private var previewImage: UIImage?
    @State private var pairedVideoURL: URL?
    @State private var metadata = EditablePhotoMetadata()
    @State private var originalMetadata = EditablePhotoMetadata()
    @State private var outputFormat: OutputImageFormat = .keepOriginal
    @State private var secondsComponent: Int = 0

    @State private var isLoadingPhoto = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var savedAssetID: String?
    @State private var showLocationPicker = false
    @State private var showPhotosPicker = false

    var body: some View {
        NavigationStack {
            Group {
                if sourceImageData != nil {
                    editorForm
                } else {
                    emptyPickerState
                }
            }
            .navigationTitle("编辑信息")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                if sourceImageData != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            Button {
                                pickedPhotoItem = nil
                                showPhotosPicker = true
                            } label: {
                                Label("从相册换图", systemImage: "photo.on.rectangle")
                            }
                            Button {
                                DocumentPickerPresenter.shared.presentSingleImagePicker { url in
                                    guard let url else { return }
                                    Task { await loadFromLocalFile(url: url) }
                                }
                            } label: {
                                Label("从文件选取 HEIF / 图片", systemImage: "doc")
                            }
                        } label: {
                            Text("换图")
                        }
                    }

                    ToolbarItem(placement: .confirmationAction) {
                        Button("存为新图") {
                            Task { await saveNewAsset() }
                        }
                        .disabled(isSaving || isLoadingPhoto)
                    }
                }
            }
            .photosPicker(
                isPresented: $showPhotosPicker,
                selection: $pickedPhotoItem,
                matching: .images,
                photoLibrary: .shared()
            )
            .onChange(of: pickedPhotoItem) { _, newItem in
                guard let newItem else { return }
                pickedPhotoItem = nil
                Task { await loadFromPhotosPickerItem(newItem) }
            }
            .task(id: appState.editorTargetAssetID) {
                guard let targetID = appState.editorTargetAssetID else { return }
                appState.editorTargetAssetID = nil
                await loadFromPHAsset(localIdentifier: targetID)
            }
            .sheet(isPresented: $showLocationPicker) {
                LocationPickerSheet(initialCoordinate: metadata.parsedCoordinate) { coord in
                    metadata.hasLocation = true
                    metadata.latitudeText = String(format: "%.6f", coord.latitude)
                    metadata.longitudeText = String(format: "%.6f", coord.longitude)
                }
            }
        }
    }

    private var emptyPickerState: some View {
        ScrollView {
            VStack(spacing: 18) {
                if isLoadingPhoto {
                    ProgressView("正在读取原图与元数据…")
                        .padding(.top, 40)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 42))
                            .foregroundStyle(Color.accentColor)
                            .padding(.top, 24)
                        Text("HEIF / 照片元数据编辑")
                            .font(.title3.weight(.semibold))
                        Text("修改拍摄时间、GPS 地点、相机与镜头型号、光圈快门 ISO 及版权备注，改完后存为系统相册新照片；若原图是实况，会同步保留动态视频。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                    }

                    VStack(spacing: 12) {
                        Button {
                            pickedPhotoItem = nil
                            showPhotosPicker = true
                        } label: {
                            Label("从系统相册选取照片", systemImage: "photo.on.rectangle")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .foregroundStyle(.white)
                                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            DocumentPickerPresenter.shared.presentSingleImagePicker { url in
                                guard let url else { return }
                                Task { await loadFromLocalFile(url: url) }
                            }
                        } label: {
                            Label("从「文件」选取 HEIF / 图片", systemImage: "folder.badge.plus")
                                .font(.body.weight(.medium))
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(DesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 20)
                }

                if let errorMessage {
                    bannerView(text: errorMessage, isError: true)
                        .padding(.horizontal, 20)
                }
            }
            .padding(.bottom, 24)
        }
        .background(DesignTokens.groupedBackground)
    }

    private var editorForm: some View {
        Form {
            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(DesignTokens.errorRed)
                }
            }

            if let savedAssetID {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("已保存为系统相册新照片", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(DesignTokens.verifiedGreen)
                            .font(.subheadline.weight(.semibold))
                        Text("原图保持不变；修改后的照片已写入系统相册。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("在相册中查看") {
                            appState.pendingInspectAssetID = savedAssetID
                            appState.selectedTab = .library
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 4)
                }
            }

            // Preview & Quick Actions
            Section {
                HStack(spacing: 12) {
                    if let previewImage {
                        Image(uiImage: previewImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 68, height: 68)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(DesignTokens.tertiaryFill)
                            .frame(width: 68, height: 68)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(sourceFilename)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            if pairedVideoURL != nil {
                                Text("LIVE")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                                    .foregroundStyle(Color.accentColor)
                            }
                        }

                        let dims = [
                            metadata.sourceFormat,
                            metadata.pixelWidth.flatMap { w in metadata.pixelHeight.map { "\(w) × \($0)" } },
                            metadata.fileSizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
                        ].compactMap { $0 }.joined(separator: " · ")
                        Text(dims)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 10) {
                    Menu {
                        ForEach(CameraPreset.all) { preset in
                            Button(preset.displayName) {
                                metadata.applyPreset(preset)
                            }
                        }
                    } label: {
                        Label("相机预设", systemImage: "camera.filters")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        metadata.stripPrivacyFields()
                    } label: {
                        Label("抹除隐私", systemImage: "eye.slash")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Button("还原") {
                        metadata = originalMetadata
                        syncSecondsFromDate()
                    }
                    .font(.caption)
                }
            }

            // Date & Time
            Section("拍摄时间与时区") {
                Toggle("写入拍摄时间", isOn: $metadata.hasDateTaken)

                if metadata.hasDateTaken {
                    DatePicker(
                        "日期与时间",
                        selection: Binding(
                            get: { metadata.dateTaken },
                            set: { newDate in
                                metadata.dateTaken = applySeconds(secondsComponent, to: newDate)
                            }
                        ),
                        displayedComponents: [.date, .hourAndMinute]
                    )

                    Stepper("秒数：\(String(format: "%02d", secondsComponent)) 秒", value: $secondsComponent, in: 0...59)
                        .onChange(of: secondsComponent) { _, newSec in
                            metadata.dateTaken = applySeconds(newSec, to: metadata.dateTaken)
                        }

                    HStack {
                        Text("时区偏移")
                        Spacer()
                        TextField("+08:00", text: $metadata.timeZoneOffset)
                            .multilineTextAlignment(.trailing)
                            .font(.body.monospaced())
                            .frame(width: 90)
                        Button("当前") {
                            metadata.timeZoneOffset = HEIFMetadataEditor.currentTimeZoneOffsetString(for: metadata.dateTaken)
                        }
                        .font(.caption)
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }

            // GPS Location
            Section("拍摄地点 (GPS)") {
                Toggle("包含 GPS 定位", isOn: $metadata.hasLocation)

                if metadata.hasLocation {
                    if let coord = metadata.parsedCoordinate {
                        Map(initialPosition: .region(MKCoordinateRegion(
                            center: coord,
                            span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)
                        ))) {
                            Marker("拍摄地点", coordinate: coord)
                                .tint(Color.accentColor)
                        }
                        .frame(height: 150)
                        .listRowInsets(EdgeInsets())
                    }

                    Button {
                        showLocationPicker = true
                    } label: {
                        Label("在地图上选点 / 搜索地点", systemImage: "map")
                    }

                    labeledField("纬度", placeholder: "例如 31.2304", text: $metadata.latitudeText, keyboard: .numbersAndPunctuation)
                    labeledField("经度", placeholder: "例如 121.4737", text: $metadata.longitudeText, keyboard: .numbersAndPunctuation)
                    labeledField("海拔 (m)", placeholder: "可选，如 12.5", text: $metadata.altitudeText, keyboard: .numbersAndPunctuation)
                }
            }

            // Camera & Lens
            Section("相机与镜头") {
                labeledField("品牌 (Make)", placeholder: "如 Apple / Leica Camera AG", text: $metadata.make)
                labeledField("机型 (Model)", placeholder: "如 iPhone 16 Pro", text: $metadata.model)
                labeledField("镜头厂商", placeholder: "如 Apple / Sony", text: $metadata.lensMake)
                labeledField("镜头型号", placeholder: "如 FE 35mm F1.4 GM", text: $metadata.lensModel)
                labeledField("软件 (Software)", placeholder: "如 iOS 18.2", text: $metadata.software)
            }

            // Exposure & Optics
            Section("曝光与光学参数") {
                labeledField("光圈 (ƒ/)", placeholder: "如 1.78", text: $metadata.fNumberText, keyboard: .decimalPad)
                labeledField("快门速度 (s)", placeholder: "如 1/250 或 0.5", text: $metadata.shutterText, keyboard: .numbersAndPunctuation)
                labeledField("感光度 (ISO)", placeholder: "如 100", text: $metadata.isoText, keyboard: .numberPad)
                labeledField("实际焦距 (mm)", placeholder: "如 6.765", text: $metadata.focalLengthText, keyboard: .decimalPad)
                labeledField("35mm 等效焦距", placeholder: "如 24", text: $metadata.focalLength35mmText, keyboard: .numberPad)
                labeledField("曝光补偿 (EV)", placeholder: "如 -0.3 或 0.7", text: $metadata.exposureBiasText, keyboard: .numbersAndPunctuation)

                Picker("白平衡", selection: $metadata.whiteBalanceMode) {
                    Text("不写入 / 清除").tag(-1)
                    Text("自动").tag(0)
                    Text("手动").tag(1)
                }

                Picker("闪光灯", selection: $metadata.flashMode) {
                    Text("不写入 / 清除").tag(-1)
                    Text("未闪光").tag(0)
                    Text("已闪光").tag(1)
                }
            }

            // Text & Rights
            Section("描述与版权") {
                labeledField("图片描述", placeholder: "可选说明文字", text: $metadata.imageDescription)
                labeledField("作者 (Artist)", placeholder: "拍摄者名称", text: $metadata.artist)
                labeledField("版权 (Copyright)", placeholder: "Copyright ...", text: $metadata.copyright)
                labeledField("备注 (UserComment)", placeholder: "自定义备注", text: $metadata.userComment)
            }

            // Output & Save
            Section {
                Picker("输出格式", selection: $outputFormat) {
                    ForEach(OutputImageFormat.allCases) { fmt in
                        Text(fmt.rawValue).tag(fmt)
                    }
                }

                Button {
                    Task { await saveNewAsset() }
                } label: {
                    HStack {
                        Spacer()
                        if isSaving {
                            ProgressView()
                                .padding(.trailing, 6)
                            Text("正在写入新照片…")
                        } else {
                            Label("保存为新照片到系统相册", systemImage: "square.and.arrow.down.on.square")
                                .font(.body.weight(.semibold))
                        }
                        Spacer()
                    }
                }
                .disabled(isSaving || isLoadingPhoto)
            } header: {
                Text("输出与保存")
            } footer: {
                Text("将生成修改后的新照片写入系统相册，不覆盖原图；若原图是 Live Photo，会保留实况视频流与配对标识。")
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func labeledField(
        _ title: String,
        placeholder: String,
        text: Binding<String>,
        keyboard: UIKeyboardType = .default
    ) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            TextField(placeholder, text: text)
                .multilineTextAlignment(.trailing)
                .keyboardType(keyboard)
                .autocorrectionDisabled()
                .foregroundStyle(.secondary)
        }
    }

    private func bannerView(text: String, isError: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? DesignTokens.errorRed : DesignTokens.verifiedGreen)
            Text(text)
                .font(.footnote)
            Spacer()
        }
        .padding(12)
        .background(DesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Loading & Saving

    private func loadFromPHAsset(localIdentifier: String) async {
        guard let asset = appState.libraryStore.asset(withLocalIdentifier: localIdentifier) else {
            errorMessage = "未在系统相册中找到该照片"
            return
        }
        isLoadingPhoto = true
        errorMessage = nil
        savedAssetID = nil
        defer { isLoadingPhoto = false }

        do {
            cleanupPairedVideo()
            let tempDir = editorTempDir()
            let loaded = try await appState.libraryStore.loadOriginalDataAndLiveVideo(for: asset, tempDir: tempDir)
            let parsed = HEIFMetadataEditor.readMetadata(
                from: loaded.imageData,
                fallbackDate: asset.creationDate,
                fallbackLocation: asset.location
            )
            applyLoaded(
                imageData: loaded.imageData,
                filename: loaded.filename,
                pairedVideo: loaded.pairedVideoURL,
                parsedMetadata: parsed
            )
        } catch {
            errorMessage = "读取相册原图失败：\(error.localizedDescription)"
        }
    }

    private func loadFromPhotosPickerItem(_ item: PhotosPickerItem) async {
        if let id = item.itemIdentifier {
            await loadFromPHAsset(localIdentifier: id)
            return
        }

        isLoadingPhoto = true
        errorMessage = nil
        savedAssetID = nil
        defer { isLoadingPhoto = false }

        do {
            cleanupPairedVideo()
            guard let data = try await item.loadTransferable(type: Data.self) else {
                errorMessage = "无法读取所选照片的数据"
                return
            }
            let parsed = HEIFMetadataEditor.readMetadata(from: data)
            let ext = parsed.sourceFormat.lowercased()
            applyLoaded(
                imageData: data,
                filename: "IMG_PICKED.\(ext.isEmpty ? "heic" : ext)",
                pairedVideo: nil,
                parsedMetadata: parsed
            )
        } catch {
            errorMessage = "读取所选照片失败：\(error.localizedDescription)"
        }
    }

    private func loadFromLocalFile(url: URL) async {
        isLoadingPhoto = true
        errorMessage = nil
        savedAssetID = nil
        defer { isLoadingPhoto = false }

        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        do {
            cleanupPairedVideo()
            let data = try Data(contentsOf: url)
            let parsed = HEIFMetadataEditor.readMetadata(from: data)
            applyLoaded(
                imageData: data,
                filename: url.lastPathComponent,
                pairedVideo: nil,
                parsedMetadata: parsed
            )
        } catch {
            errorMessage = "读取文件失败：\(error.localizedDescription)"
        }
    }

    private func applyLoaded(
        imageData: Data,
        filename: String,
        pairedVideo: URL?,
        parsedMetadata: EditablePhotoMetadata
    ) {
        sourceImageData = imageData
        sourceFilename = filename
        previewImage = UIImage(data: imageData)
        pairedVideoURL = pairedVideo
        metadata = parsedMetadata
        originalMetadata = parsedMetadata
        outputFormat = .keepOriginal
        syncSecondsFromDate()
    }

    private func saveNewAsset() async {
        guard let sourceImageData else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        do {
            let newID = try await HEIFMetadataEditor.saveEditedAsset(
                sourceImageData: sourceImageData,
                sourceFilename: sourceFilename,
                pairedVideoURL: pairedVideoURL,
                metadata: metadata,
                outputFormat: outputFormat,
                archiveIntoLiveTakeAlbum: appState.archiveToLiveTakeAlbum,
                workingDirectory: editorTempDir()
            )
            savedAssetID = newID
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func syncSecondsFromDate() {
        secondsComponent = Calendar.current.component(.second, from: metadata.dateTaken)
    }

    private func applySeconds(_ sec: Int, to date: Date) -> Date {
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        comps.second = sec
        return cal.date(from: comps) ?? date
    }

    private func editorTempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("LiveTakeEditor", isDirectory: true)
    }

    private func cleanupPairedVideo() {
        if let pairedVideoURL {
            try? FileManager.default.removeItem(at: pairedVideoURL)
            self.pairedVideoURL = nil
        }
    }
}
