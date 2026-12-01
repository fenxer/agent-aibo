import AiboCore
import AppKit
import ImageIO
import SwiftUI

enum ExtensionOutcomeKind: Equatable {
    case running
    case completed
    case warning
    case failed

    var title: LocalizedStringResource {
        switch self {
        case .running:
            LocalizedStringResource(
                "extension-outcome-running",
                defaultValue: "Running",
                comment: "Badge on a plugin window while the plugin is working."
            )
        case .completed:
            LocalizedStringResource(
                "extension-outcome-completed",
                defaultValue: "Completed",
                comment: "Badge on a plugin window after a normal result."
            )
        case .warning:
            LocalizedStringResource(
                "extension-outcome-warning",
                defaultValue: "Warning",
                comment: "Badge on a plugin window for a warning, including a missing dependency."
            )
        case .failed:
            LocalizedStringResource(
                "extension-outcome-failed",
                defaultValue: "Failed",
                comment: "Badge on a plugin window when the result was not the expected output."
            )
        }
    }

    var symbol: String? {
        switch self {
        case .running: nil
        case .completed: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .failed: "xmark.circle.fill"
        }
    }

    /// Opaque hues so `Glass.tint` can dye the capsule. Running stays clear.
    var glassTint: Color? {
        switch self {
        case .running: nil
        case .completed: .green
        case .warning: .yellow
        case .failed: .red
        }
    }

    var content: Color {
        switch self {
        case .running: .primary
        case .completed, .failed: .white
        case .warning: .black
        }
    }
}

struct ExtensionDependencyRowModel: Identifiable, Equatable {
    var issue: ExtensionDependencyIssue
    var icon: ExtensionIcon
    var directory: URL?
    var enabled: Bool

    var id: String { issue.id }
}

struct ExtensionRunningCard: View {
    var name: String
    var directory: URL?
    var icon: ExtensionIcon
    var message: String

    var body: some View {
        VStack(alignment: .leading, spacing: ExtensionBubbleMetrics.pluginHeaderSpacing) {
            ExtensionOutcomeHeader(name: name, directory: directory, icon: icon, kind: .running)
            ScrollView {
                Text(message)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .textSelection(.enabled)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollContentBackground(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(ExtensionBubbleMetrics.runningWellPadding)
            .background {
                ExtensionWindowContentFill(
                    topRadius: ExtensionBubbleMetrics.inputCornerRadius,
                    color: Color(nsColor: .secondarySystemFill)
                )
            }
            .padding(.top, -ExtensionBubbleMetrics.windowHeaderContentTrim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct ExtensionOutcomeCard: View {
    var name: String
    var directory: URL?
    var icon: ExtensionIcon
    var kind: ExtensionOutcomeKind
    var text: String
    var copiesIssue: Bool
    var showsHome = false
    var onCopy: () -> Void
    var onClose: () -> Void
    var onHome: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: ExtensionBubbleMetrics.pluginHeaderSpacing) {
            ExtensionOutcomeHeader(name: name, directory: directory, icon: icon, kind: kind)
            VStack(alignment: .leading, spacing: ExtensionBubbleMetrics.pluginHeaderSpacing) {
                ExtensionOutcomeBody(text: text)
                    .padding(ExtensionBubbleMetrics.formPadding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background {
                        ExtensionWindowContentFill(
                            topRadius: ExtensionBubbleMetrics.groupCornerRadius,
                            color: Color(nsColor: .secondarySystemFill)
                        )
                    }
                    .clipShape(
                        ConcentricRectangle(
                            uniformTopCorners: .fixed(ExtensionBubbleMetrics.groupCornerRadius),
                            uniformBottomCorners: .concentric(
                                minimum: .fixed(ExtensionBubbleMetrics.groupCornerRadius)
                            )
                        )
                    )
                ExtensionOutcomeActions(
                    copiesIssue: copiesIssue,
                    showsHome: showsHome,
                    onCopy: onCopy,
                    onClose: onClose,
                    onHome: onHome
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct ExtensionDependencyCard: View {
    var name: String
    var directory: URL?
    var icon: ExtensionIcon
    var rows: [ExtensionDependencyRowModel]
    var installingID: String?
    var onInstall: (String) -> Void
    var onEnabled: (Bool, String) -> Void
    var onCopy: () -> Void
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: ExtensionBubbleMetrics.pluginHeaderSpacing) {
            ExtensionOutcomeHeader(name: name, directory: directory, icon: icon, kind: .warning)
            Text("Missing Dependency")
                .font(.system(size: ExtensionBubbleMetrics.fieldFontSize))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: ExtensionBubbleMetrics.dependencyTitleHeight, alignment: .leading)
                .padding(.top, -ExtensionBubbleMetrics.windowHeaderContentTrim)
            ScrollView {
                VStack(spacing: ExtensionBubbleMetrics.dependencyRowSpacing) {
                    ForEach(rows) { row in
                        ExtensionDependencyRow(
                            row: row,
                            isInstalling: installingID == row.issue.subjectID,
                            onInstall: { onInstall(row.issue.subjectID) },
                            onEnabled: { onEnabled($0, row.issue.subjectID) }
                        )
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            ExtensionOutcomeActions(copiesIssue: true, onCopy: onCopy, onClose: onClose)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct ExtensionOutcomeHeader: View {
    var name: String
    var directory: URL?
    var icon: ExtensionIcon
    var kind: ExtensionOutcomeKind

    var body: some View {
        HStack(spacing: ExtensionBubbleMetrics.windowGlassButtonSpacing) {
            pluginMark
            Spacer(minLength: 8)
            ExtensionOutcomeBadge(kind: kind)
                .modifier(ExtensionWindowGlassButton(tint: kind.glassTint))
            ExtensionBubbleCornerButton()
                .modifier(ExtensionWindowGlassButton())
        }
        .modifier(ExtensionWindowTitleBand())
    }

    private var pluginMark: some View {
        HStack(spacing: 6) {
            ExtensionIconBadge(
                icon: icon,
                directory: directory,
                side: ExtensionBubbleMetrics.pluginIconSize,
                cornerRadius: ExtensionBubbleMetrics.pluginIconCornerRadius,
                symbolPointSize: 14
            )
            Text(name)
                .font(.system(size: 14))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }
}

private struct ExtensionOutcomeBadge: View {
    var kind: ExtensionOutcomeKind

    var body: some View {
        HStack(spacing: 4) {
            mark
            Text(kind.title)
                .font(.system(size: 12))
                .lineLimit(1)
        }
        .foregroundStyle(kind.content)
        .padding(.leading, 4)
        .padding(.trailing, 6)
        .frame(height: ExtensionBubbleMetrics.pluginHeaderHeight)
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private var mark: some View {
        if kind == .running {
            ProgressView()
                .controlSize(.small)
                .tint(kind.content)
        } else if let symbol = kind.symbol {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .symbolRenderingMode(.monochrome)
        }
    }
}

private struct ExtensionOutcomeBody: View {
    var text: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .textSelection(.enabled)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .frame(minHeight: 36)
    }
}

struct ExtensionImageOutcomeCard: View {
    var name: String
    var directory: URL?
    var icon: ExtensionIcon
    var image: ExtensionPromptImage
    var onCopy: () -> Void
    var onDownload: () -> Void
    var onHome: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: ExtensionBubbleMetrics.pluginHeaderSpacing) {
            ExtensionOutcomeHeader(name: name, directory: directory, icon: icon, kind: .completed)
            preview
                .layoutPriority(1)
            Text(caption)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            ExtensionWindowActionBar(showsHome: true, onHome: onHome) {
                Button(String(localized: "Copy"), action: onCopy)
                    .buttonStyle(.borderedProminent)
                Button(String(localized: "Download"), action: onDownload)
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var preview: some View {
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(minHeight: 72)
            .overlay {
                GeometryReader { geo in
                    let fitted = fittedSize(in: geo.size)
                    ZStack {
                        if let thumbnail = image.thumbnail {
                            Image(nsImage: thumbnail)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: fitted.width, height: fitted.height)
                                .accessibilityLabel(caption)
                        } else {
                            Text(String(localized: "This format can't be previewed. You can still download it."))
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(ExtensionBubbleMetrics.runningWellPadding)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .background {
                ExtensionWindowContentFill(
                    topRadius: ExtensionBubbleMetrics.groupCornerRadius,
                    color: Color(nsColor: .secondarySystemFill)
                )
            }
    }

    /// Original pixel size when it fits. Otherwise the largest proportional size inside the well.
    private func fittedSize(in container: CGSize) -> CGSize {
        let inset = ExtensionBubbleMetrics.runningWellPadding
        let available = CGSize(
            width: max(1, container.width - inset * 2),
            height: max(1, container.height - inset * 2)
        )
        let natural: CGSize
        if image.pixelWidth > 0, image.pixelHeight > 0 {
            natural = CGSize(width: CGFloat(image.pixelWidth), height: CGFloat(image.pixelHeight))
        } else if let thumbnail = image.thumbnail, thumbnail.size.width > 0, thumbnail.size.height > 0 {
            natural = thumbnail.size
        } else {
            return available
        }
        let scale = min(1, available.width / natural.width, available.height / natural.height)
        return CGSize(width: floor(natural.width * scale), height: floor(natural.height * scale))
    }

    private var caption: String {
        var parts = [image.label]
        if image.pixelWidth > 0, image.pixelHeight > 0 {
            parts.append("\(image.pixelWidth) × \(image.pixelHeight)")
        }
        parts.append(fileSize)
        return parts.joined(separator: " · ")
    }

    private var fileSize: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(image.bytes.count))
    }
}

enum ExtensionImageMeasurement {
    struct Result {
        var pixelWidth: Int
        var pixelHeight: Int
        var thumbnail: NSImage?
    }

    static func measure(_ data: Data) -> Result {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return Result(pixelWidth: 0, pixelHeight: 0, thumbnail: nil)
        }
        var width = 0
        var height = 0
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
            let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            if (5...8).contains(orientation) {
                swap(&width, &height)
            }
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 640,
        ]
        let thumbnail: NSImage?
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            thumbnail = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        } else {
            thumbnail = nil
        }
        return Result(pixelWidth: width, pixelHeight: height, thumbnail: thumbnail)
    }
}

private struct ExtensionOutcomeActions: View {
    var copiesIssue: Bool
    var showsHome = false
    var onCopy: () -> Void
    var onClose: () -> Void
    var onHome: () -> Void = {}

    var body: some View {
        ExtensionWindowActionBar(showsHome: showsHome, onHome: onHome) {
            if copiesIssue {
                Button("Copy Issue", action: onCopy)
                    .buttonStyle(.borderedProminent)
            } else {
                Button("Copy", action: onCopy)
                    .buttonStyle(.borderedProminent)
            }
            Button("Close", action: onClose)
                .buttonStyle(.bordered)
        }
    }
}

private struct ExtensionDependencyRow: View {
    var row: ExtensionDependencyRowModel
    var isInstalling: Bool
    var onInstall: () -> Void
    var onEnabled: (Bool) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ExtensionIconBadge(
                icon: row.icon,
                directory: row.directory,
                side: 28,
                cornerRadius: 6,
                symbolPointSize: 14
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(row.issue.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !row.issue.summary.isEmpty {
                    Text(row.issue.summary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            remedy
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: ExtensionBubbleMetrics.dependencyRowHeight, maxHeight: ExtensionBubbleMetrics.dependencyRowHeight)
        .background {
            RoundedRectangle(cornerRadius: ExtensionBubbleMetrics.groupCornerRadius, style: .continuous)
                .fill(Color(nsColor: .tertiarySystemFill))
        }
    }

    @ViewBuilder
    private var remedy: some View {
        switch row.issue.remedy {
        case .install:
            Button(action: onInstall) {
                if isInstalling {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text("Install")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isInstalling)
        case .enable:
            Toggle(
                "Turn On",
                isOn: Binding(
                    get: { row.enabled },
                    set: { onEnabled($0) }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .fixedSize()
        case .unavailable:
            EmptyView()
        }
    }
}
