import GitLiteCore
import SwiftUI

struct ImageComparison: View {
    let service: GitService
    let path: String
    let diff: FileDiff
    let change: FileChange?
    let revision: String?
    let reloadToken: String

    @ViewState private var before: Version?
    @ViewState private var after: Version?
    @ViewState private var fraction = 0.5
    @ViewState private var mode = 0
    @ViewState private var loading = true

    static func supports(_ path: String) -> Bool {
        ["png", "jpg", "jpeg", "gif", "webp", "heic", "icns", "svg"].contains((path as NSString).pathExtension.lowercased())
    }

    static func isSVG(_ path: String) -> Bool {
        (path as NSString).pathExtension.lowercased() == "svg"
    }

    private struct Version {
        let image: NSImage
        let info: String

        init?(_ data: Data?) {
            guard let data, let image = NSImage(data: data) else { return nil }
            let rep = image.representations.first
            let w = (rep?.pixelsWide ?? 0) > 0 ? rep!.pixelsWide : Int(image.size.width)
            let h = (rep?.pixelsHigh ?? 0) > 0 ? rep!.pixelsHigh : Int(image.size.height)
            self.image = image
            let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
            info = (w > 0 && h > 0) ? "\(w)×\(h) · \(size)" : size
        }
    }

    private func blob(_ ref: String, _ file: String) async -> Version? {
        guard let result = try? await service.runner.run(arguments: ["show", ref + ":" + file], in: path),
              result.succeeded else { return nil }
        return Version(result.bytes)
    }

    private func load() async {
        let initialLoad = (before == nil && after == nil)
        if initialLoad { loading = true }
        let old = change?.originalPath ?? diff.oldPath ?? diff.filePath
        let loadedBefore: Version?
        let loadedAfter: Version?

        if let revision {
            loadedBefore = await blob(revision + "^1", old)
            loadedAfter = await blob(revision, diff.filePath)
        } else if change?.isStaged == true {
            loadedBefore = await blob("HEAD", old)
            loadedAfter = await blob("", diff.filePath)
        } else {
            loadedBefore = await blob("HEAD", old)
            let url = URL(fileURLWithPath: path).appendingPathComponent(diff.filePath)
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               values.isRegularFile == true, (values.fileSize ?? Int.max) <= 16_777_216 {
                loadedAfter = Version(try? Data(contentsOf: url, options: .mappedIfSafe))
            } else {
                loadedAfter = nil
            }
        }
        guard !Task.isCancelled else { return }
        before = loadedBefore
        after = loadedAfter
        loading = false
    }

    @ViewBuilder
    private func picture(_ version: Version?, tag: String) -> some View {
        ZStack(alignment: .topLeading) {
            CheckerboardBackground()
            if let version {
                Image(nsImage: version.image)
                    .resizable()
                    .scaledToFit()
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("无此版本或无法预览")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Text(tag)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75)
        )
    }

    var body: some View {
        let sourceLabel = revision == nil ? "HEAD" : "父提交"
        let targetLabel = revision == nil ? (change?.isStaged == true ? "暂存区" : "工作区") : "此提交"

        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Picker("模式", selection: $mode) {
                    Text("并排").tag(0)
                    Text("卷帘").tag(1)
                    Text("叠加").tag(2)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 220)

                Spacer()

                Text("\(sourceLabel) \(before?.info ?? "—")  →  \(targetLabel) \(after?.info ?? "—")")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if loading {
                ProgressView("正在加载图片...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if mode == 0 {
                HStack(spacing: 12) {
                    picture(before, tag: sourceLabel)
                    picture(after, tag: targetLabel)
                }
            } else {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        CheckerboardBackground()
                        if let before {
                            Image(nsImage: before.image)
                                .resizable()
                                .scaledToFit()
                                .padding(14)
                                .frame(width: geo.size.width, height: geo.size.height)
                        }
                        if let after {
                            Image(nsImage: after.image)
                                .resizable()
                                .scaledToFit()
                                .padding(14)
                                .frame(width: geo.size.width, height: geo.size.height)
                                .opacity(mode == 2 ? fraction : 1)
                                .mask(alignment: .leading) {
                                    Rectangle()
                                        .frame(width: geo.size.width * (mode == 1 ? fraction : 1))
                                }
                        }

                        if mode == 1 {
                            let splitX = geo.size.width * fraction
                            ZStack {
                                Rectangle()
                                    .fill(Color.accentColor)
                                    .frame(width: 2)
                                Circle()
                                    .fill(Color(nsColor: .windowBackgroundColor))
                                    .frame(width: 24, height: 24)
                                    .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2))
                                    .overlay(
                                        Image(systemName: "arrow.left.and.right")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(Color.accentColor)
                                    )
                                    .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                            }
                            .position(x: splitX, y: geo.size.height / 2)

                            HStack {
                                Text(targetLabel)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(.ultraThinMaterial, in: Capsule())
                                Spacer()
                                Text(sourceLabel)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }
                            .padding(10)
                            .frame(maxHeight: .infinity, alignment: .top)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75)
                    )
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0).onChanged { value in
                            fraction = max(0, min(1, value.location.x / max(1, geo.size.width)))
                        }
                    )
                }

                HStack(spacing: 10) {
                    Text(mode == 1 ? "卷帘位置" : "叠加透明度")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Slider(value: $fraction)
                    Text("\(Int(fraction * 100))%")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .trailing)
                }
            }
        }
        .padding(14)
        .background(Color(nsColor: .textBackgroundColor))
        .task(id: reloadToken) {
            await load()
        }
    }
}

private struct CheckerboardBackground: View {
    var body: some View {
        Canvas { context, size in
            let tile: CGFloat = 12
            let cols = Int(ceil(size.width / tile))
            let rows = Int(ceil(size.height / tile))
            let light = Color.primary.opacity(0.03)
            let dark = Color.primary.opacity(0.075)
            for row in 0..<rows {
                for col in 0..<cols {
                    let rect = CGRect(x: CGFloat(col) * tile, y: CGFloat(row) * tile, width: tile, height: tile)
                    context.fill(Path(rect), with: .color((row + col).isMultiple(of: 2) ? light : dark))
                }
            }
        }
    }
}
