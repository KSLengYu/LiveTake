import SwiftUI
import MapKit

struct LocationPickerSheet: View {
    let initialCoordinate: CLLocationCoordinate2D
    let onConfirm: (CLLocationCoordinate2D) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var cameraPosition: MapCameraPosition
    @State private var selectedCoordinate: CLLocationCoordinate2D
    @State private var searchQuery = ""
    @State private var searchResults: [MKMapItem] = []
    @State private var isSearching = false

    init(initialCoordinate: CLLocationCoordinate2D?, onConfirm: @escaping (CLLocationCoordinate2D) -> Void) {
        let fallback = CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737)
        let coord = initialCoordinate ?? fallback
        self.initialCoordinate = coord
        self.onConfirm = onConfirm
        _selectedCoordinate = State(initialValue: coord)
        _cameraPosition = State(initialValue: .region(MKCoordinateRegion(
            center: coord,
            span: MKCoordinateSpan(latitudeDelta: 0.03, longitudeDelta: 0.03)
        )))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索城市、地标或详细地址", text: $searchQuery)
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        .onSubmit {
                            Task { await performSearch() }
                        }
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                            searchResults = []
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    if isSearching {
                        ProgressView()
                            .controlSize(.small)
                    } else if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("搜索") {
                            Task { await performSearch() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(DesignTokens.secondarySurface)

                if !searchResults.isEmpty {
                    List(searchResults.indices, id: \.self) { index in
                        let item = searchResults[index]
                        Button {
                            let coord = item.placemark.coordinate
                            selectedCoordinate = coord
                            cameraPosition = .region(MKCoordinateRegion(
                                center: coord,
                                span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
                            ))
                            searchResults = []
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name ?? "未知地点")
                                    .font(.subheadline.weight(.medium))
                                if let title = item.placemark.title, !title.isEmpty {
                                    Text(title)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                    .listStyle(.plain)
                    .frame(maxHeight: 200)
                }

                MapReader { proxy in
                    Map(position: $cameraPosition) {
                        Marker("选定位置", coordinate: selectedCoordinate)
                            .tint(Color.accentColor)
                    }
                    .onTapGesture { point in
                        if let coord = proxy.convert(point, from: .local) {
                            selectedCoordinate = coord
                        }
                    }
                    .overlay(alignment: .top) {
                        Text("轻点地图任意位置即可放置坐标点")
                            .font(.caption)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.top, 10)
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("当前选中坐标")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(String(format: "%.6f, %.6f", selectedCoordinate.latitude, selectedCoordinate.longitude))
                            .font(.subheadline.monospaced())
                    }
                    Spacer()
                    Button("确认位置") {
                        onConfirm(selectedCoordinate)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(16)
                .background(DesignTokens.secondarySurface)
            }
            .navigationTitle("选择拍摄位置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                }
            }
        }
    }

    private func performSearch() async {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearching = true
        defer { isSearching = false }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = q
        let search = MKLocalSearch(request: request)
        if let response = try? await search.start() {
            searchResults = response.mapItems
        } else {
            searchResults = []
        }
    }
}
