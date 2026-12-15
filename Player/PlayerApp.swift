import SwiftUI
import AVKit

@main
struct PlayerApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}

struct Entry: Identifiable, Hashable {
    let url: URL
    var id: String { url.absoluteString }
    var name: String { url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent }
    var isDir: Bool { url.absoluteString.hasSuffix("/") }
    var ext: String { url.pathExtension.lowercased() }
    var isVideo: Bool { ["mp4","mov","m4v","mkv","avi","webm","ts","flv","wmv"].contains(ext) }
    var isAudio: Bool { ["mp3","m4a","aac","flac","wav","ogg"].contains(ext) }
    var isImage: Bool { ["jpg","jpeg","png","gif","webp","heic"].contains(ext) }
    var icon: String { isDir ? "folder.fill" : isVideo ? "film.fill" : isAudio ? "music.note" : isImage ? "photo.fill" : "doc.fill" }
}

@MainActor
final class Browser: ObservableObject {
    @Published var entries: [Entry] = []
    @Published var loading = false
    @Published var error: String?
    func load(_ url: URL) async {
        loading = true; error = nil
        do {
            var req = URLRequest(url: url); req.timeoutInterval = 15
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw NSError(domain: "HTTP", code: h.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(h.statusCode)"]) }
            let html = String(decoding: data, as: UTF8.self)
            entries = Self.parse(html, base: url)
            if entries.isEmpty { error = "目录为空，或服务器没开目录列表。电脑上先运行文件服务器（见设置页说明）。" }
        } catch { self.error = "连不上：\(error.localizedDescription)\n检查：手机 Tailscale 已开、电脑文件服务器已启动、地址端口正确。" ; entries = [] }
        loading = false
    }
    static func parse(_ html: String, base: URL) -> [Entry] {
        var out: [Entry] = []; var seen = Set<String>()
        let re = try! NSRegularExpression(pattern: #"href\s*=\s*["']([^"']+)["']"#, options: .caseInsensitive)
        for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let r = Range(m.range(at: 1), in: html) else { continue }
            let href = String(html[r])
            if href.hasPrefix("?") || href.hasPrefix("#") || href.hasPrefix("javascript:") { continue }
            guard let u = URL(string: href, relativeTo: base)?.absoluteURL else { continue }
            if u.absoluteString == base.absoluteString { continue }
            // skip parent link
            if href == "../" || href == ".." { continue }
            if seen.insert(u.absoluteString).inserted { out.append(Entry(url: u)) }
        }
        return out.sorted { a, b in
            if a.isDir != b.isDir { return a.isDir }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}

struct ContentView: View {
    @AppStorage("serverURL") var serverURL = "http://100.73.161.45:8080/"
    @State var path: [URL] = []
    @State var showSettings = false
    var root: URL { URL(string: serverURL) ?? URL(string: "http://100.73.161.45:8080/")! }
    var body: some View {
        NavigationStack(path: $path) {
            FolderView(url: root, isRoot: true)
                .navigationDestination(for: URL.self) { FolderView(url: $0, isRoot: false) }
                .toolbar { ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape.fill") }
                } }
                .sheet(isPresented: $showSettings) { SettingsView(serverURL: $serverURL) { path = [] } }
        }
        .preferredColorScheme(.dark)
    }
}

struct FolderView: View {
    let url: URL; let isRoot: Bool
    @StateObject var browser = Browser()
    @State var query = ""
    @State var playing: Entry?
    @State var directURL = ""
    @State var filter = "全部"
    var shown: [Entry] {
        var list = browser.entries
        switch filter {
        case "文件夹": list = list.filter { $0.isDir }
        case "视频": list = list.filter { $0.isVideo }
        case "图片": list = list.filter { $0.isImage }
        case "音频": list = list.filter { $0.isAudio }
        default: break
        }
        return query.isEmpty ? list : list.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if isRoot {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("我的电脑 · ves").font(.title2.bold())
                        Text("Tailscale / 局域网 NAS · 瀑布流浏览 · 点视频直接播放").font(.caption).foregroundStyle(.secondary)
                    }.padding(.horizontal)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(["全部","文件夹","视频","图片","音频"], id: \.self) { f in
                                Button(f) { filter = f }
                                    .buttonStyle(.borderedProminent)
                                    .tint(filter == f ? .cyan : .gray.opacity(0.4))
                            }
                        }.padding(.horizontal)
                    }
                    HStack {
                        TextField("粘贴视频直链 http://…/movie.mp4", text: $directURL)
                            .textFieldStyle(.roundedBorder)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("播放") { if let u = URL(string: directURL.trimmingCharacters(in: .whitespaces)) { playing = Entry(url: u) } }
                            .buttonStyle(.borderedProminent).disabled(directURL.isEmpty)
                    }.padding(.horizontal)
                }
                if browser.loading { HStack { ProgressView(); Text("加载中…") }.padding(.horizontal) }
                if let e = browser.error { Text(e).foregroundStyle(.orange).font(.callout).padding(.horizontal) }
                // 瀑布流网格：文件夹/电视剧/电影海报墙
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 108, maximum: 160), spacing: 14)], spacing: 14) {
                    ForEach(shown) { entry in
                        if entry.isDir {
                            NavigationLink(value: entry.url) { tile(entry) }.foregroundStyle(.primary)
                        } else if entry.isVideo || entry.isAudio {
                            Button { playing = entry } label: { tile(entry) }.foregroundStyle(.primary)
                        } else if entry.isImage {
                            NavigationLink { ImageView(url: entry.url) } label: { tile(entry) }.foregroundStyle(.primary)
                        } else { tile(entry).foregroundStyle(.secondary) }
                    }
                }.padding(.horizontal)
            }.padding(.vertical)
        }
        .navigationTitle(isRoot ? "NekoPlayer" : (url.lastPathComponent.removingPercentEncoding ?? "文件夹"))
        .searchable(text: $query, prompt: "搜索电视剧/文件")
        .refreshable { await browser.load(url) }
        .task(id: url) { await browser.load(url) }
        .fullScreenCover(item: $playing) { PlayerView(entry: $0) }
    }
    func tile(_ e: Entry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(e.isDir ? Color.yellow.opacity(0.18) : Color.cyan.opacity(0.15))
                    .aspectRatio(0.78, contentMode: .fit)
                Image(systemName: e.icon).font(.system(size: 40))
                    .foregroundStyle(e.isDir ? .yellow : .cyan)
                if e.isVideo || e.isAudio {
                    Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(8)
                }
            }
            Text(e.name).font(.caption).lineLimit(3).multilineTextAlignment(.leading)
            if e.isVideo && !["mp4","mov","m4v"].contains(e.ext) {
                Text("\(e.ext.uppercased()) 可能不支持").font(.caption2).foregroundStyle(.orange)
            }
        }
    }
    func row(_ e: Entry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: e.icon).foregroundStyle(e.isDir ? .yellow : .cyan).frame(width: 26)
            VStack(alignment: .leading) {
                Text(e.name).lineLimit(2)
                if e.isVideo && !["mp4","mov","m4v"].contains(e.ext) {
                    Text("\(e.ext.uppercased()) 系统播放器可能不支持，建议转 MP4").font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            if e.isVideo || e.isAudio { Image(systemName: "play.circle.fill").foregroundStyle(.cyan) }
        }
    }
}

struct PlayerView: View {
    let entry: Entry
    @Environment(\.dismiss) var dismiss
    @State var player: AVPlayer?
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            if let player { VideoPlayer(player: player).ignoresSafeArea() }
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.title).foregroundStyle(.white.opacity(0.85))
            }.padding()
        }
        .onAppear {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            let p = AVPlayer(url: entry.url); player = p; p.play()
        }
        .onDisappear { player?.pause() }
    }
}

struct ImageView: View {
    let url: URL
    var body: some View {
        AsyncImage(url: url) { img in img.resizable().scaledToFit() } placeholder: { ProgressView() }
            .navigationTitle(url.lastPathComponent.removingPercentEncoding ?? "")
    }
}

struct SettingsView: View {
    @Binding var serverURL: String
    var onSave: () -> Void
    @Environment(\.dismiss) var dismiss
    @State var draft = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("服务器地址") {
                    TextField("http://100.73.161.45:8080/", text: $draft)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    Button("Tailscale 电脑 ves（100.73.161.45:8080）") { draft = "http://100.73.161.45:8080/" }
                    Button("局域网示例（改成电脑 IP）") { draft = "http://192.168.1.10:8080/" }
                }
                Section("电脑上先开文件服务器") {
                    Text("Windows 电脑打开终端，在要看的文件夹里运行：\n\npython -m http.server 8080\n\n然后手机开 Tailscale，回到本 App 下拉刷新，就能浏览并播放 MP4/MOV。看完在电脑按 Ctrl+C 关闭。")
                        .font(.callout)
                    Text("注意：mkv/avi 等格式 iOS 系统播放器不支持，请转 MP4（H.264）再播。").font(.callout).foregroundStyle(.orange)
                }
            }
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") {
                    var s = draft.trimmingCharacters(in: .whitespaces)
                    if !s.hasSuffix("/") { s += "/" }
                    serverURL = s; onSave(); dismiss()
                } }
            }
            .onAppear { draft = serverURL }
        }
    }
}
