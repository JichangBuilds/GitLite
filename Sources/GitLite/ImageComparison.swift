import GitLiteCore
import SwiftUI

struct ImageComparison: View {
    let service: GitService
    let path: String
    let diff: FileDiff
    let change: FileChange?
    let revision: String?
    @ViewState private var before: Version?
    @ViewState private var after: Version?
    @ViewState private var fraction = 0.5
    @ViewState private var mode = 0
    @ViewState private var loading = true

    static func supports(_ path: String) -> Bool {
        ["png", "jpg", "jpeg", "gif", "webp", "heic", "icns", "svg"].contains((path as NSString).pathExtension.lowercased())
    }

    private struct Version {
        let image: NSImage
        let info: String
        init?(_ data: Data?) {
            guard let data, let image = NSImage(data: data), let rep = image.representations.first else { return nil }
            self.image = image
            let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
            info = "\(rep.pixelsWide)×\(rep.pixelsHigh) · \(size)"
        }
    }

    private func blob(_ ref: String, _ file: String) async -> Version? {
        guard let result = try? await service.runner.run(arguments: ["show", ref + ":" + file], in: path),
              result.succeeded else { return nil }
        return Version(result.bytes)
    }

    private func load() async {
        let old = change?.originalPath ?? diff.oldPath ?? diff.filePath
        if let revision {
            before = await blob(revision + "^1", old)
            after = await blob(revision, diff.filePath)
        } else if change?.isStaged == true {
            before = await blob("HEAD", old)
            after = await blob("", diff.filePath)
        } else {
            before = await blob("HEAD", old)
            let url = URL(fileURLWithPath: path).appendingPathComponent(diff.filePath)
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               values.isRegularFile == true, (values.fileSize ?? Int.max) <= 16_777_216 {
                after = Version(try? Data(contentsOf: url, options: .mappedIfSafe))
            }
        }
        loading = false
    }

    @ViewBuilder private func picture(_ version: Version?) -> some View {
        if let version {
            Image(nsImage: version.image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Text("无此版本或无法预览").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    var body: some View {
        VStack {
            Picker("模式", selection: $mode) {
                Text("并排").tag(0)
                Text("卷帘").tag(1)
                Text("叠加").tag(2)
            }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 240)
            let source = revision == nil ? "HEAD" : "父提交"
            let target = revision == nil ? (change?.isStaged == true ? "暂存区" : "工作区") : "此提交"
            Text("\(source) \(before?.info ?? "—") → \(target) \(after?.info ?? "—")").font(.caption).monospacedDigit()
            if loading { ProgressView() }
            if mode == 0 {
                HStack { picture(before); Divider(); picture(after) }
            } else {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        picture(before)
                        picture(after).opacity(mode == 2 ? fraction : 1)
                            .mask(alignment: .leading) { Rectangle().frame(width: geo.size.width * (mode == 1 ? fraction : 1)) }
                        if mode == 1 {
                            Color.accentColor.frame(width: 2).offset(x: geo.size.width * fraction)
                        }
                    }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged {
                        fraction = max(0, min(1, $0.location.x / max(1, geo.size.width)))
                    })
                }
                Slider(value: $fraction)
            }
        }.padding().task { await load() }
    }
}
