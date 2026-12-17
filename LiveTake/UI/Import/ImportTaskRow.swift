import SwiftUI

struct ImportTaskRow: View {
    let record: ImportTaskRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: leadingIcon)
                    .foregroundStyle(statusColor)
                    .font(.body)

                Text(record.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                Text(record.status.rawValue)
                    .font(.caption)
                    .foregroundStyle(statusColor)
            }

            if record.status != .completed && record.status != .failed {
                ProgressView(value: record.progress)
                    .tint(Color.accentColor)
            }

            HStack(spacing: 6) {
                Text(record.detectedFormat.rawValue)
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if record.status == .completed {
                    if record.savedAsLivePhoto {
                        statusChip("实况", tint: Color.accentColor)
                    }
                    if record.preservedEXIF {
                        statusChip("EXIF", tint: DesignTokens.verifiedGreen)
                    }
                    if record.preservedGPS {
                        statusChip("GPS", tint: DesignTokens.verifiedGreen)
                    }
                } else {
                    Text(record.detailMessage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if record.savedAssetIdentifier != nil && record.status == .completed {
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            if record.status == .completed && !record.savedAsLivePhoto && record.detailMessage.contains("苹果实况") {
                Text(record.detailMessage)
                    .font(.caption2)
                    .foregroundStyle(DesignTokens.cautionOrange)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }

    private func statusChip(_ label: String, tint: Color) -> some View {
        Text(label)
            .font(.caption2.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private var leadingIcon: String {
        switch record.status {
        case .completed:
            return record.savedAsLivePhoto ? "livephoto" : "checkmark.circle.fill"
        case .failed:
            return "xmark.circle.fill"
        default:
            return "arrow.down.circle"
        }
    }

    private var statusColor: Color {
        switch record.status {
        case .completed: return DesignTokens.verifiedGreen
        case .failed: return DesignTokens.errorRed
        default: return Color.accentColor
        }
    }
}
