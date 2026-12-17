import SwiftUI
import Photos
import MapKit

struct EXIFInspectorSheet: View {
    let asset: PHAsset
    let summary: EXIFSummary
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("相机与光学参数") {
                    LabeledContent("拍摄设备", value: summary.cameraTitle)
                    if let lens = summary.lensModel, !lens.isEmpty {
                        LabeledContent("镜头", value: lens)
                    }
                    if let focal = summary.formattedFocalLength {
                        LabeledContent("等效焦距") {
                            Text(focal).monospacedDigit()
                        }
                    }
                    if let aperture = summary.formattedAperture {
                        LabeledContent("光圈") {
                            Text(aperture).monospacedDigit()
                        }
                    }
                    if let shutter = summary.formattedShutter {
                        LabeledContent("快门速度") {
                            Text(shutter).monospacedDigit()
                        }
                    }
                    if let iso = summary.formattedISO {
                        LabeledContent("感光度") {
                            Text(iso).monospacedDigit()
                        }
                    }
                }

                Section("文件与时间") {
                    if let date = summary.dateTaken ?? asset.creationDate {
                        LabeledContent("拍摄时间", value: date.formatted(date: .long, time: .standard))
                    }
                    if let w = summary.pixelWidth, let h = summary.pixelHeight {
                        LabeledContent("分辨率") {
                            Text("\(w) × \(h)").monospacedDigit()
                        }
                    }
                    if let fmt = summary.formatDescription {
                        LabeledContent("编码格式", value: fmt)
                    }
                    if let size = summary.fileSizeBytes {
                        LabeledContent("文件大小", value: ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                    }
                    LabeledContent("实况属性", value: asset.mediaSubtypes.contains(.photoLive) ? "原生 Live Photo" : "静态媒体")
                    if let liveID = summary.makerAppleContentID {
                        LabeledContent("Apple 实况 ID") {
                            Text(liveID)
                                .font(.caption.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }

                if let coord = summary.coordinate {
                    Section("拍摄位置") {
                        Map(initialPosition: .region(MKCoordinateRegion(
                            center: coord,
                            span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)
                        ))) {
                            Marker("拍摄地点", coordinate: coord)
                                .tint(Color.accentColor)
                        }
                        .frame(height: 170)
                        .listRowInsets(EdgeInsets())

                        LabeledContent("经纬度") {
                            Text(String(format: "%.5f, %.5f", coord.latitude, coord.longitude))
                                .font(.caption.monospaced())
                        }
                        if let alt = summary.altitude {
                            LabeledContent("海拔") {
                                Text(String(format: "%.1f m", alt)).monospacedDigit()
                            }
                        }
                    }
                } else {
                    Section("拍摄位置") {
                        Label("无 GPS 定位信息", systemImage: "location.slash")
                            .foregroundStyle(.secondary)
                    }
                }

                ForEach(summary.sections) { section in
                    DisclosureGroup(section.title) {
                        ForEach(section.items) { entry in
                            HStack(alignment: .top) {
                                Text(entry.key)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 12)
                                Text(entry.value)
                                    .font(.caption.monospaced())
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                    }
                }
            }
            .navigationTitle("照片信息")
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
