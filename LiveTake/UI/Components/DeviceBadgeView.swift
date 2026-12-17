import SwiftUI

struct DeviceBadgeView: View {
    let device: NormalizedCameraDevice
    let style: DeviceIconStyle
    var size: CGFloat = 30

    @ObservedObject private var customStore = CustomDeviceImageStore.shared
    @ObservedObject private var productStore = DeviceProductPhotoService.shared
    @ObservedObject private var brandLogoStore = DeviceBrandLogoService.shared

    var body: some View {
        let _ = customStore.revision
        let _ = productStore.revision
        let _ = brandLogoStore.revision
        Group {
            if style == .deviceAppearance && !device.isUnknown {
                if let custom = customStore.image(for: device.displayName) {
                    productPhotoCard(image: custom)
                } else if device.allowOnlineProductLookup, let fetched = productStore.cachedImage(for: device) {
                    productPhotoCard(image: fetched)
                } else if device.allowOnlineProductLookup {
                    brandLogoView
                        .frame(width: size, height: size)
                        .task(id: device.displayName) {
                            productStore.ensureLoaded(for: device)
                        }
                } else {
                    brandLogoView
                        .frame(width: size, height: size)
                }
            } else {
                brandLogoView
                    .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }

    private func productPhotoCard(image: UIImage) -> some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(Color.white)
            .frame(width: size, height: size)
            .overlay {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.06)
            }
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
            )
    }

    // MARK: - Brand Logo Style

    @ViewBuilder
    private var brandLogoView: some View {
        if device.isUnknown {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color(.tertiarySystemFill))
                .overlay {
                    Image(systemName: "camera.metering.unknown")
                        .font(.system(size: size * 0.48, weight: .medium))
                        .foregroundStyle(.secondary)
                }
        } else if let officialLogo = brandLogoStore.cachedLogo(for: device) {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color.white)
                .frame(width: size, height: size)
                .overlay {
                    Image(uiImage: officialLogo)
                        .resizable()
                        .scaledToFit()
                        .padding(size * 0.12)
                }
                .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                )
        } else {
            fallbackBrandBadge
                .task(id: DeviceBrandLogoService.cacheKey(for: device) ?? "") {
                    brandLogoStore.ensureLoaded(for: device)
                }
        }
    }

    @ViewBuilder
    private var fallbackBrandBadge: some View {
        switch device.brand {
            case .apple:
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(Color(.label))
                    .overlay {
                        Image(systemName: "apple.logo")
                            .font(.system(size: size * 0.52, weight: .medium))
                            .foregroundStyle(Color(.systemBackground))
                    }
            case .dji:
                badgePill(bg: Color(red: 0.11, green: 0.12, blue: 0.14), fg: .white, text: "DJI", italic: true)
                    .overlay(alignment: .topTrailing) {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: size * 0.18, height: size * 0.18)
                            .padding(size * 0.12)
                    }
            case .sony:
                badgePill(bg: Color(red: 0.08, green: 0.08, blue: 0.09), fg: .white, text: "SONY", fontScale: 0.25)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(Color(red: 0.92, green: 0.44, blue: 0.14))
                            .frame(height: max(1.5, size * 0.08))
                            .padding(.horizontal, size * 0.16)
                            .padding(.bottom, size * 0.12)
                    }
            case .canon:
                badgePill(bg: Color(red: 0.72, green: 0.07, blue: 0.11), fg: .white, text: "Canon", fontScale: 0.24)
            case .nikon:
                badgePill(bg: Color(red: 0.98, green: 0.80, blue: 0.08), fg: .black, text: "Nikon", fontScale: 0.25, italic: true)
            case .fujifilm:
                badgePill(bg: Color(red: 0.10, green: 0.13, blue: 0.11), fg: Color(red: 0.0, green: 0.76, blue: 0.46), text: "FUJI", fontScale: 0.26)
            case .leica:
                Circle()
                    .fill(Color(red: 0.86, green: 0.08, blue: 0.14))
                    .overlay {
                        Text("Leica")
                            .font(.system(size: size * 0.28, weight: .bold, design: .serif))
                            .italic()
                            .foregroundStyle(.white)
                    }
            case .ricoh:
                badgePill(bg: Color(red: 0.12, green: 0.12, blue: 0.13), fg: .white, text: "GR", fontScale: 0.38)
            case .hasselblad:
                badgePill(bg: Color(red: 0.16, green: 0.17, blue: 0.19), fg: .white, text: "H", fontScale: 0.45, serif: true)
            case .panasonic:
                badgePill(bg: Color(red: 0.07, green: 0.22, blue: 0.56), fg: .white, text: "LUMIX", fontScale: 0.21)
            case .olympus:
                badgePill(bg: Color(red: 0.08, green: 0.17, blue: 0.38), fg: Color(red: 0.96, green: 0.76, blue: 0.18), text: "OM", fontScale: 0.34)
            case .insta360:
                badgePill(bg: Color(red: 0.12, green: 0.12, blue: 0.13), fg: Color(red: 0.99, green: 0.82, blue: 0.16), text: "360", fontScale: 0.32)
            case .gopro:
                badgePill(bg: Color(red: 0.06, green: 0.58, blue: 0.86), fg: .white, text: "GoPro", fontScale: 0.22)
            case .xiaomi:
                badgePill(bg: Color(red: 0.98, green: 0.42, blue: 0.07), fg: .white, text: "MI", fontScale: 0.36)
            case .oppo:
                badgePill(bg: Color(red: 0.02, green: 0.52, blue: 0.31), fg: .white, text: "OPPO", fontScale: 0.23)
            case .vivo:
                badgePill(bg: Color(red: 0.24, green: 0.46, blue: 0.96), fg: .white, text: "vivo", fontScale: 0.27)
            case .huawei:
                badgePill(bg: Color(red: 0.76, green: 0.09, blue: 0.14), fg: .white, text: "HW", fontScale: 0.31)
            case .honor:
                badgePill(bg: Color(red: 0.08, green: 0.16, blue: 0.34), fg: .white, text: "HONOR", fontScale: 0.21)
            case .samsung:
                badgePill(bg: Color(red: 0.08, green: 0.16, blue: 0.48), fg: .white, text: "Galaxy", fontScale: 0.22)
            case .google:
                badgePill(bg: Color(.secondarySystemGroupedBackground), fg: .primary, text: "Pixel", fontScale: 0.26)
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
                    )
            case .other, .unknown:
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(Color(.tertiarySystemFill))
                    .overlay {
                        Image(systemName: "camera.fill")
                            .font(.system(size: size * 0.44))
                            .foregroundStyle(.secondary)
                    }
        }
    }

    private func badgePill(
        bg: Color,
        fg: Color,
        text: String,
        fontScale: CGFloat = 0.30,
        italic: Bool = false,
        serif: Bool = false
    ) -> some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(bg)
            .overlay {
                Text(text)
                    .font(.system(size: size * fontScale, weight: .bold, design: serif ? .serif : .rounded))
                    .italic(italic)
                    .foregroundStyle(fg)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 2)
            }
    }
}
