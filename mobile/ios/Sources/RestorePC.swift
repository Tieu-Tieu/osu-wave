import SwiftUI
import CryptoKit
import ZIPFoundation

struct RestoreTrack: Codable, Identifiable {
    let title, artist, hash: String
    let setId: Int
    let mapId: Int?
    var bytes: Int? = nil
    var popular: Bool? = nil
    var modes: Int? = nil
    var id: String { hash }
    var reference: Song { Song(title: title, artist: artist, setId: setId, mapId: mapId) }
    var valid: Bool {
        (1...2147483647).contains(setId) && (1...2147483647).contains(mapId ?? 1)
            && hash.utf8.count == 64 && hash.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

struct RestoreList: Codable {
    let ticket: String
    let songs: [RestoreTrack]
    private static let path = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("restore-installed.json")
    static func clear() { try? FileManager.default.removeItem(at: path) }
    static var exists: Bool { FileManager.default.fileExists(atPath: path.path) }
    static func allowed(_ ticket: String) -> Bool {
        if ticket.hasPrefix("cloud:") {
            guard let token = RoomLogin.cloud() else { return false }
            return ticket == "cloud:" + token
        }
        return ticket == identity()
    }
    static func identity() -> String? {
        guard let pc = PairedPC.read(), pc.allowed else { return nil }
        return SHA256.hash(data: Data(pc.key.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func load() throws -> RestoreList {
        let data = try Data(contentsOf: path)
        guard data.count <= 32 << 20 else { throw Catalog.Problem.oversized }
        let result = try JSONDecoder().decode(Self.self, from: data)
        guard result.ticket == identity(), result.songs.allSatisfy({ $0.valid }) else { throw Catalog.Problem.invalid }
        return result
    }
    private struct Page: Decodable {
        let version, cursor, total: Int
        let installedOnly: Bool
        let songs: [RestoreTrack]
    }
    static func sync(_ client: PCTransport, version: Int, progress: @escaping @MainActor (String) -> Void) async throws {
        guard PairedPC.read()?.pin == client.invite.fingerprint, let ticket = identity() else { return }
        var songs = [RestoreTrack]()
        var cursor = 0
        repeat {
            try Task.checkCancellation()
            let data = try await client.read("/restore/\(version)/\(cursor)", limit: 128 << 10)
            let page = try JSONDecoder().decode(Page.self, from: data)
            guard page.installedOnly, page.version == version, (0...50000).contains(page.total),
                  page.cursor <= page.total, page.cursor > cursor || page.total == 0 && page.cursor == 0 && cursor == 0,
                  page.songs.count <= page.cursor - cursor, page.songs.allSatisfy({ $0.valid }) else {
                throw Catalog.Problem.invalid
            }
            songs += page.songs
            cursor = page.cursor
            await progress("\(cursor)/\(page.total)")
            if cursor == page.total { break }
        } while true
        let bytes = try JSONEncoder().encode(Self(ticket: ticket, songs: songs))
        guard bytes.count <= 32 << 20 else { throw Catalog.Problem.oversized }
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Task.checkCancellation()
        guard identity() == ticket else { throw Catalog.Problem.invalid }
        try bytes.write(to: path, options: [.atomic, .completeFileProtection])
        var file = path
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try? file.setResourceValues(attributes)
        await progress("✓ \(songs.count)")
    }
}

private final class MirrorLimits: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if max(totalBytesWritten, totalBytesExpectedToWrite) > 256 << 20 { downloadTask.cancel() }
    }
}

enum MirrorRestore {
    enum Failure: Error { case pause, unavailable }
    enum Source: String, CaseIterable {
        case hinai = "https://mirror.hinamizawa.ai/api/v1/hinai/d/"
        case mino = "https://catboy.best/d/"
    }
    struct Batch {
        private var preferred = Source.hinai
        private var blocked = Set<Source>()
        mutating func choose(_ attempt: (Source) async throws -> URL) async throws -> URL {
            let order = [preferred] + Source.allCases.filter { $0 != preferred }
            for source in order where !blocked.contains(source) {
                try Task.checkCancellation()
                do {
                    let result = try await attempt(source)
                    preferred = source
                    return result
                } catch Failure.unavailable { blocked.insert(source) }
                catch Failure.pause { throw Failure.pause }
                catch Catalog.Problem.lowSpace { throw Catalog.Problem.lowSpace }
                catch { try Task.checkCancellation() }
            }
            if blocked.count == Source.allCases.count { throw Failure.pause }
            throw Catalog.Problem.invalid
        }
    }
    static func request(for song: RestoreTrack, source: Source = .hinai) -> URLRequest {
        let url = URL(string: "\(source.rawValue)\(song.setId)n")!
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("osu!wave/2.1-preview19 (https://github.com/tohrumeow/osu-wave)", forHTTPHeaderField: "User-Agent")
        return request
    }
    static func download(_ song: RestoreTrack, ticket: String, source: Source) async throws -> URL {
        try await verifiedDownload(song,source: source) { RestoreList.allowed(ticket) }
    }
    static func downloadForRoom(_ song: RestoreTrack, source: Source) async throws -> URL {
        try await verifiedDownload(song,source: source) { !Task.isCancelled }
    }
    private static func verifiedDownload(_ song: RestoreTrack, source: Source, allowed: () -> Bool) async throws -> URL {
        guard song.valid, allowed() else { throw Failure.pause }
        let request = Self.request(for: song, source: source)
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (tmp, response) = try await session.download(for: request, delegate: MirrorLimits())
        defer { try? FileManager.default.removeItem(at: tmp) }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if [429,451,410].contains(code) { throw Failure.pause }
        if [403,503].contains(code) { throw Failure.unavailable }
        guard response.url == request.url, code == 200, allowed(),
              let size = try tmp.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 256 << 20 else {
            throw Catalog.Problem.invalid
        }
        try Task.checkCancellation()
        let result = try verifiedArchive(tmp, song)
        guard !Task.isCancelled, allowed() else {
            try? FileManager.default.removeItem(at: result)
            throw Failure.pause
        }
        return result
    }

    // Only the matched audio goes through the normal importer. Never hand a
    // third-party ZIP with extra files or playlists to the pending import queue.
    static func verifiedArchive(_ file: URL, _ song: RestoreTrack) throws -> URL {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let report = Catalog.ImportReport()
        report.restore = song
        let hits = try Catalog.maps(file, folder: dir, report: report, bundle: false)
        if report.lowSpace { throw Catalog.Problem.lowSpace }
        guard song.valid, hits.count == 1, let name = hits.first?.file,
              name.hasPrefix(song.hash + ".") else { throw Catalog.Problem.invalid }
        let audio = dir.appendingPathComponent(name)
        let entry = "audio." + audio.pathExtension
        func clean(_ s: String) -> String { s.components(separatedBy: .newlines).joined(separator: " ") }
        let chart = Data("""
        osu file format v14
        [General]
        AudioFilename: \(entry)
        [Metadata]
        Title:\(clean(song.title))
        Artist:\(clean(song.artist))
        BeatmapSetID:\(song.setId)
        BeatmapID:\(song.mapId ?? 0)
        WaveCompact:1
        """.utf8)
        let temp = dir.appendingPathComponent("verified.zip")
        do {
            let zip = try Archive(url: temp, accessMode: .create)
            try zip.addEntry(with: "map.osu", type: .file, uncompressedSize: Int64(chart.count)) { start, length in
                chart.subdata(in: Int(start)..<(Int(start)+length))
            }
            try zip.addEntry(with: entry, fileURL: audio)
        }
        try Task.checkCancellation()
        try fm.createDirectory(at: PCTransport.staging, withIntermediateDirectories: true)
        let dest = PCTransport.staging.appendingPathComponent(UUID().uuidString + ".zip")
        try fm.moveItem(at: temp, to: dest)
        return dest
    }
}

enum RestoreFilter: Hashable {
    case all, frequent
    func rows(_ songs: [RestoreTrack], query: String) -> [RestoreTrack] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if self == .all && term.isEmpty { return songs }
        return songs.filter { song in
            (self == .all || song.popular == true) &&
                (term.isEmpty || (song.artist + " — " + song.title).localizedCaseInsensitiveContains(term))
        }
    }
}

struct RestoreView: View {
    @AppStorage("vinylStyle") private var vinyl = false
    let index: Catalog.Index
    let receive: ([URL]) -> Void
    var cloud = false
    @Environment(\.dismiss) private var dismiss
    @State private var reload = 0
    @State private var onlyMissing = false
    @State private var options = false
    @State private var capacity = 0
    @State private var free = 0
    @State private var songs = [RestoreTrack]()
    @State private var ticket = ""
    @State private var query = ""
    @State private var selected = Set<String>()
    @State private var local = Set<String>()
    @State private var filter = RestoreFilter.all
    @State private var confirm = false
    @State private var status = ""
    @State private var job: Task<Void,Never>?
    private var selectedBytes: Int {
        songs.reduce(0) { $0 + (selected.contains($1.id) ? ($1.bytes ?? 0) : 0) }
    }
    private func start() {
        let batch = songs.filter { selected.contains($0.id) }
        job = Task { @MainActor in
            var done = Set<String>()
            var consecutive = 0
            var mirrors = MirrorRestore.Batch()
            for (i,song) in batch.enumerated() {
                if Task.isCancelled { break }
                status = "↓ \(i+1)/\(batch.count)"
                do {
                    let result = try await mirrors.choose { source in
                        try await MirrorRestore.download(song, ticket: ticket, source: source)
                    }
                    receive([result])
                    done.insert(song.id)
                    consecutive = 0
                } catch MirrorRestore.Failure.pause { break }
                catch Catalog.Problem.lowSpace { break }
                catch { consecutive += 1; if consecutive >= 3 { break } }
            }
            selected.subtract(done)
            local.formUnion(done)
            status = "✓ \(done.count)/\(batch.count)" + (done.count == batch.count ? "" : " · " + PCText.failed)
            free = (try? FileManager.default.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity) ?? free
            job = nil
        }
    }
    private var library: some View {
        let matches = filter.rows(songs, query: query)
        let visible = onlyMissing ? matches.filter { !local.contains($0.id) } : matches
        let ids = Set(visible.map(\.id)).subtracting(local)
        let checked = !ids.isEmpty && ids.isSubset(of: selected)
        let total = selectedBytes
        let fits = total + (8 << 20) < free
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach([RestoreFilter.all, .frequent], id: \.self) { tab in
                    Button { filter = tab } label: {
                        VStack(spacing: 12) {
                            Text(tab == .all ? L("Вся музыка", "All music") : PCText.cloud_top)
                                .font(.custom("Manrope",size: 14).weight(.bold)).lineLimit(1).minimumScaleFactor(0.75)
                                .foregroundStyle(filter == tab ? WaveDesign.accent : Color.secondary)
                            Rectangle().fill(filter == tab ? WaveDesign.accent : Color.white.opacity(0.12)).frame(height: 2)
                        }.padding(.top, 12).contentShape(Rectangle())
                    }
                }
            }.frame(height: 44)
            WaveSearch(query: $query,options: { options = true }).padding(.top,15).padding(.bottom,9)
                .confirmationDialog(L("Вся музыка", "All music"),isPresented: $options) {
                    Button(L("Вся музыка", "All music")) { onlyMissing = false }
                    Button(L("Только недостающие", "Missing only")) { onlyMissing = true }
                }
            HStack {
                Text(visible.count == songs.count ? String(songs.count) : "\(visible.count) / \(songs.count)").foregroundStyle(.secondary)
                Spacer()
                Button(checked ? PCText.pc_unselect : PCText.pc_select) {
                    if checked { selected.subtract(ids) } else { selected.formUnion(ids) }
                }.disabled(ids.isEmpty)
            }.font(WaveDesign.font(13,685)).frame(height: 33)
            if visible.isEmpty {
                Text(filter == .frequent && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                     ? PCText.pc_no_top : PCText.pc_no_results).foregroundStyle(.secondary).padding()
                Spacer()
            } else {
                List(visible) { song in
                    let saved = local.contains(song.id)
                    Button {
                        if !selected.insert(song.id).inserted { selected.remove(song.id) }
                    } label: {
                        HStack(spacing: 12) {
                            SongThumbnail(file: index.resolve(song.reference).file, title: song.title)
                            VStack(alignment: .leading) {
                                Text(song.title).font(WaveDesign.font(15,730)).lineLimit(1)
                                Text(song.artist).lineLimit(1).font(WaveDesign.font(12.5,570)).foregroundStyle(WaveDesign.muted)
                            }
                            Spacer()
                            if saved {
                                Text(PCText.pc_local).font(WaveDesign.font(12)); WaveGlyph("check",22)
                            } else {
                                if let bytes = song.bytes, bytes > 0 {
                                    Text(String(format: "%.1f MB", Double(bytes) / 1000000)).font(.caption).foregroundStyle(.secondary)
                                }
                                if selected.contains(song.id) {
                                    WaveGlyph("check",17).foregroundStyle(WaveDesign.base).frame(width: 25,height: 25).background(WaveDesign.accent,in: Circle())
                                } else { Circle().strokeBorder(WaveDesign.muted,lineWidth: 1).frame(width: 25,height: 25) }
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(saved)
                        .listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 8,leading: 8,bottom: 8,trailing: 8))
                        .listRowBackground(RoundedRectangle(cornerRadius: 11).fill(selected.contains(song.id) ? WaveDesign.accent.opacity(0.10) : Color.clear).padding(.vertical,2))
                }.listStyle(.plain).compatHiddenListBackground().compatDismissesKeyboard().padding(.horizontal,-8)
            }
            HStack {
                Text(L("Выбрано", "Selected") + " " + String(selected.count)).bold()
                Spacer()
                Text(PCText.free + String(format: " %.1f GB", Double(free)/1073741824)).foregroundStyle(.secondary)
            }.font(WaveDesign.font(13)).padding(.vertical,10)
            GeometryReader { geo in
                let full = CGFloat(max(1,capacity))
                let used = max(0,full-CGFloat(free))
                HStack(spacing: 0) {
                    Color(red: 116/255,green: 105/255,blue: 121/255).frame(width: geo.size.width*used/full)
                    WaveDesign.accent.frame(width: geo.size.width*min(CGFloat(total),full-used)/full)
                    Color.white.opacity(0.15)
                }.clipShape(Capsule())
            }.frame(height: 5).padding(.bottom,16)
            if !selected.isEmpty && !fits { Text(PCText.space).font(.caption) }
            Button { confirm = true } label: {
                HStack(spacing: 10) {
                    WaveGlyph("import")
                    Text(PCText.saveone + (total > 0 ? String(format: " · %.1f MB",Double(total)/1000000) : ""))
                }.font(WaveDesign.font(15,790)).frame(maxWidth: .infinity,minHeight: 54)
                    .background(WaveDesign.accent,in: RoundedRectangle(cornerRadius: vinyl ? 9 : 15))
            }.foregroundStyle(WaveDesign.base).disabled(selected.isEmpty || !fits).opacity(selected.isEmpty || !fits ? 0.45 : 1)
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: { WaveGlyph("left",23).frame(width: 44,height: 44) }
                Spacer()
                Text(cloud ? PCText.cloud_music : PCText.restore).font(WaveDesign.font(19,700)).tracking(-0.7).lineLimit(1).minimumScaleFactor(0.75)
                Spacer()
                Button { reload += 1 } label: { WaveGlyph("refresh").frame(width: 44,height: 44) }.disabled(job != nil)
            }.padding(.horizontal,-10).frame(height: 54)
            if !status.isEmpty { Text(status).font(.footnote) }
            if job != nil { Button(L("Отмена", "Cancel")) { job?.cancel() } }
            else if !songs.isEmpty { library }
            else if status.isEmpty { Text(PCText.nothing) }
        }
        .padding(.horizontal,21).padding(.bottom,4).navigationBarHidden(true)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VinylSurface(name: vinyl ? "vinyl_paper" : "classic_paper"))
        .navigationTitle(cloud ? PCText.cloud_music : PCText.restore)
        .alert("hinai / Mino · \(selected.count)", isPresented: $confirm) {
            Button(PCText.saveone) { start() }
            Button(L("Отмена", "Cancel"), role: .cancel) {}
        } message: { Text(PCText.notice) }
        .onDisappear { job?.cancel() }
        .task(id: reload) {
            do {
                status = "…"
                capacity = (try? FileManager.default.temporaryDirectory.resourceValues(forKeys: [.volumeTotalCapacityKey]).volumeTotalCapacity) ?? 0
                free = (try? FileManager.default.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity) ?? Int.max
                #if DEBUG && targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("--preview-downloads") {
                    let names = ["Northern Lights","Midnight Loop","星の海","Snow","Cold Rain","Afterglow","Spring"]
                    let artists = ["Signal","Luma","Aoi","Wave","Iris","July","Wave"]
                    songs = names.indices.map { i in
                        RestoreTrack(title: names[i], artist: artists[i], hash: String(i), setId: 350+i, mapId: 550+i, bytes: 4100000+i*532000)
                    }
                    selected = ["1", "2"]
                    status = ""
                    return
                }
                #endif
                let snapshot: RestoreList
                if cloud { snapshot = try await RoomLogin.songs() }
                else { snapshot = try await Task.detached { try RestoreList.load() }.value }
                try Task.checkCancellation()
                status = ""
                ticket = snapshot.ticket
                var seen = Set<String>()
                songs = snapshot.songs.filter { seen.insert($0.id).inserted }
                local = Set(songs.compactMap { index.resolve($0.reference).file == nil ? nil : $0.id })
                selected.formIntersection(songs.map(\.id))
                selected.subtract(local)
            } catch is CancellationError { return }
            catch RoomLogin.Failure.limited {
                status = L("Лимит запросов. Попробуй позже или подключись по QR.", "Request limit reached. Try later or connect via QR.")
            } catch { status = cloud ? PCText.cloud_wait : PCText.offline }
        }
    }
}
