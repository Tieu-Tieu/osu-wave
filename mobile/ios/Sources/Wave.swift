import SwiftUI
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers

private extension Playlist {
    var displayName: String { desktopLikes == true ? PCText.favorites : name }
}

final class Player: NSObject, ObservableObject {
    @Published var current: Song?
    @Published var playing = false
    @Published var error = ""
    @Published var artwork: UIImage?
    private var systemArt: MPMediaItemArtwork?
    private var artID = UUID()
    weak var room: ListeningRoom?
    @Published private(set) var following = false
    @Published private(set) var canSkip = true
    private var saved: Song?
    private var deck: GuestDeck?
    var elapsed: Double { (following ? deck : audio)?.elapsed ?? 0 }
    var length: Double { (following ? deck : audio)?.length ?? 0 }

    func allowSkip(_ value: Bool) {
        canSkip = value
        let commands = MPRemoteCommandCenter.shared()
        commands.nextTrackCommand.isEnabled = value
        commands.previousTrackCommand.isEnabled = value
    }
    func beginFollowing() {
        guard !following else { return }
        pause()
        saved = current
        following = true
        allowSkip(false)
        clearGuest()
    }
    func clearGuest() {
        guard following, deck != nil || current != nil else { return }
        deck = nil
        current = nil
        playing = false
        refreshArt()
        publish()
    }
    func endFollowing() {
        guard following else { return }
        clearGuest()
        following = false
        allowSkip(true)
        current = saved
        saved = nil
        refreshArt()
        publish()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    func sync(_ song: Song, _ frame: RoomFrame, position: Double, held: Bool) throws {
        guard following, let file = song.file else { return }
        let changed = current?.file != file || deck == nil
        if changed {
            clearGuest()
            deck = try GuestDeck(Self.folder.appendingPathComponent(file), duration: frame.duration)
            deck?.configure(mix, volume: gain)
            current = song
            refreshArt()
        }
        guard let deck else { return }
        if held && !changed && !playing { return }
        if try deck.sync(frame, position: held ? deck.elapsed : position, held: held) || changed {
            playing = deck.playing
            publish()
        }
    }
    func seek(_ seconds: Double) {
        guard !following else { return }
        do { try audio?.move(to: seconds,play: playing) }
        catch { playing = false; self.error = L("Аудиовыход недоступен", "Audio output unavailable") }
        publish()
    }

    func refreshArt() {
        let token = UUID()
        artID = token
        systemArt = nil
        artwork = nil
        guard let file = current?.file else { return }
        let url = Self.folder.appendingPathComponent(file)
        DispatchQueue.global(qos: .utility).async {
            guard let image = Art.cover(for: url) else { return }
            DispatchQueue.main.async {
                guard self.artID == token else { return }
                self.artwork = image
                self.systemArt = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.updateNowPlaying()
            }
        }
    }
    var connectCommand: ((Bool) -> Void)?
    weak var streamOutput: PCStreamOutput?
    func restoreCommands() {
        connectCommand = nil
        streamOutput = nil
        updateNowPlaying()
    }
    func connectInfo(_ song: PCSong, _ elapsed: Double, _ length: Double, _ playing: Bool) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: song.title, MPMediaItemPropertyArtist: song.artist,
            MPMediaItemPropertyPlaybackDuration: length,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0
        ]
    }
    private var audio: GuestDeck?
    @Published var shuffled = false
    @Published var repeatOne = false
    private(set) var lengths = UserDefaults.standard.dictionary(forKey: "localSongLengths") as? [String:Int] ?? [:]
    private(set) var plays = UserDefaults.standard.dictionary(forKey: "localPlayCounts") as? [String:Int] ?? [:]
    func restoreCounts(_ counts: [String:Int]) {
        plays.merge(counts) { max($0, $1) }
        UserDefaults.standard.set(plays, forKey: "localPlayCounts")
    }
    @Published var gain: Float = 1 { didSet { applyMix() } }
    @Published var mix = PlaybackMix.restore() {
        didSet {
            applyMix()
            if let data = try? JSONEncoder().encode(mix) { UserDefaults.standard.set(data,forKey: "playbackEQ") }
        }
    }
    private func applyMix() {
        audio?.configure(mix, volume: gain)
        deck?.configure(mix, volume: gain)
        streamOutput?.configure(mix, volume: gain)
    }
    @Published private(set) var speed = 1.0
    @Published private(set) var preserve = true
    var mod: WaveMod? {
        WaveMod.allCases.first { $0.rate == speed && ($0.preserve == preserve || speed == 1) }
    }
    func apply(_ mod: WaveMod) { setRate(mod.rate,preserve: mod.preserve) }
    func setRate(_ value: Double, preserve: Bool) {
        guard !following, connectCommand == nil, value.isFinite else { return }
        speed = max(0.5,min(2,(value*100).rounded()/100))
        self.preserve = preserve
        audio?.setRate(speed,preserve: preserve)
        publish()
    }
    private(set) var queue: [Song] = []
    func chooseQueued(_ position: Int) {
        guard !following, connectCommand == nil, queue.indices.contains(position) else { return }
        index = position
        load()
    }
    private var index = 0
    // Share only the next contiguous run of public maps.
    func roomPage(_ page: Int, full: Bool = false) -> RoomPage? {
        guard let song = current, let first = song.sharedTrack, queue.indices.contains(index), !following else { return nil }
        if full {
            let tracks = queue.compactMap { $0.sharedTrack }
            guard !tracks.isEmpty else { return nil }
            let start = (0...((tracks.count-1)/4)).contains(page) ? page*4 : 0
            return RoomPage(start: start, total: tracks.count, items: Array(tracks.dropFirst(start).prefix(4)))
        }
        if repeatOne { return RoomPage(start: 0,total: 1,items: [first]) }
        guard !shuffled else { return nil }
        var end = index+1
        while end < queue.count, let id = queue[end].setId, (1...2147483647).contains(id) { end += 1 }
        let count = end-index-1
        guard count > 0 else { return nil }
        let start = (0...((count-1)/4)).contains(page) ? page*4 : 0
        let slice = queue[(index+1+start)..<min(end,index+5+start)]
        let result = RoomPage(start: start, total: count, items: slice.compactMap { $0.sharedTrack })
        return result.valid ? result : nil
    }

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Wave", isDirectory: true)
    }

    override init() {
        super.init()
        let controls = MPRemoteCommandCenter.shared()
        func bind(_ command: MPRemoteCommand, _ action: @escaping (Player) -> Void) {
            command.isEnabled = true
            command.addTarget { [weak self] _ in
                DispatchQueue.main.async { if let self { action(self) } }
                return .success
            }
        }
        bind(controls.playCommand) { $0.resume() }
        bind(controls.pauseCommand) { $0.pause() }
        bind(controls.nextTrackCommand) { $0.skip(1) }
        bind(controls.previousTrackCommand) { $0.skip(-1) }
        NotificationCenter.default.addObserver(self, selector: #selector(route),
            name: AVAudioSession.routeChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted),
            name: AVAudioSession.interruptionNotification, object: nil)
    }

    @objc private func route(_ note: Notification) {
        if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
            DispatchQueue.main.async { self.pause() }
        }
    }
    @objc private func interrupted(_ note: Notification) {
        if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
            DispatchQueue.main.async { self.pause() }
        }
    }

    func start(_ rows: [Song], at offset: Int) {
        guard !following else { room?.open = true; return }
        queue = rows.filter { $0.file != nil }
        index = rows.prefix(offset).filter { $0.file != nil }.count
        load()
    }

    private func load() {
        guard queue.indices.contains(index), let file = queue[index].file else { return }
        audio?.pause()
        audio = nil
        current = nil
        systemArt = nil
        playing = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        do {
            let source = try GuestDeck(Self.folder.appendingPathComponent(file))
            source.onFinish = { [weak self, weak source] in
                guard let self, let source, self.audio === source else { return }
                self.finished()
            }
            audio = source
            source.setRate(speed, preserve: preserve)
            source.configure(mix,volume: gain)
            current = queue[index]
            lengths[file] = Int(length)
            UserDefaults.standard.set(lengths, forKey: "localSongLengths")
            plays[file, default: 0] += 1
            UserDefaults.standard.set(plays, forKey: "localPlayCounts")
            refreshArt()
            resume()
        } catch { self.error = L("Не удалось открыть аудио", "Could not open audio"); publish() }
    }
    func skip(_ by: Int) {
        guard connectCommand == nil else { return }
        if following { _ = room?.wire?.skip(by); return }
        guard !queue.isEmpty else { return }
        let step = shuffled && by == 1 && queue.count > 1 ? Int.random(in: 1..<queue.count) : by
        index = (index + step + queue.count) % queue.count
        load()
    }
    func pause() {
        if let connectCommand { connectCommand(false); return }
        if following { room?.setHeld(true); return }
        audio?.pause()
        playing = false
        publish()
    }
    func resume() {
        if let connectCommand { connectCommand(true); return }
        if following { room?.setHeld(false); return }
        guard let audio else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)
            try session.setActive(true)
            if !audio.playing { try audio.move(to: audio.elapsed, play: true) }
            playing = audio.playing
            if !playing { error = L("Не удалось запустить трек", "Could not play this track") }
            publish()
        } catch { self.error = L("Аудиовыход недоступен", "Audio output unavailable") }
    }
    private func publish() {
        room?.wire?.pulse()
        updateNowPlaying()
    }
    private func updateNowPlaying() {
        guard connectCommand == nil else { return }
        guard let song = current else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title, MPMediaItemPropertyArtist: song.artist,
            MPMediaItemPropertyPlaybackDuration: length,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? (following ? (deck?.rate ?? 1.0) : Double(speed)) : 0.0
        ]
        if let systemArt { info[MPMediaItemPropertyArtwork] = systemArt }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
    private func finished() {
        guard !following else { return }
        if repeatOne { load(); return }
        if shuffled || index + 1 < queue.count { skip(1) }
        else {
            playing = false
            current = nil
            systemArt = nil
            refreshArt()
            audio = nil
            publish()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

@main struct WaveApp: App {
    @StateObject private var player = Player()
    var body: some Scene {
        WindowGroup { LibraryView(player: player).preferredColorScheme(.dark) }
    }
}

struct ImportQueue {
    private var files: [URL] = []

    mutating func enqueue(_ urls: [URL]) {
        var known = Set(files)
        for url in urls where url.isFileURL && known.insert(url).inserted {
            files.append(url)
        }
    }

    mutating func take(whenReady ready: Bool) -> [URL] {
        guard ready else { return [] }
        defer { files.removeAll() }
        return files
    }
}

struct LibraryView: View {
    @ObservedObject var player: Player
    @StateObject private var room = ListeningRoom()
    @StateObject private var pc = PCModel()
    @AppStorage("waveLanguage") private var language = WaveLanguage.initial
    @State private var catalog = Catalog()
    @State private var rows: [Song] = []
    @State private var list = -1
    @State private var gallery = false
    @State private var importingFromGallery = false
    @State private var remoteRows = [Song: PCSong]()
    @State private var modeBits = [String: Int]()
    @State private var mode = 0
    @State private var modesOpen = false
    @State private var restored: RestoreList?
    @State private var mirrors = [Song: RestoreTrack]()
    @State private var chosenMirror: RestoreTrack?
    @State private var downloading: String?
    private var offlineIndexKey: String {
        guard pc.saved?.allowed == true, pc.library == nil || pc.message == PCText.error else { return "" }
        return pc.saved?.pin ?? ""
    }
    @MainActor private func fetchRoomSong() async {
        guard room.automatic, let song = room.needed, song.valid, !failed,
              player.following, room.phase == .live else { return }
        // Coalesce quick skips. Never import a request after leaving or switching songs.
        do { try await Task.sleep(nanoseconds: 450_000_000) } catch { return }
        guard room.needed?.hash == song.hash, !Task.isCancelled else { return }
        room.fetching = song.hash
        defer { if room.fetching == song.hash { room.fetching = nil } }
        var staged: URL?
        defer { if let staged { try? FileManager.default.removeItem(at: staged) } }
        do {
            if let link = pc.link, let items = pc.library?.songs {
                let set = items.filter { $0.setId == song.setId }
                let exact = set.filter { song.mapId != nil && $0.mapId == song.mapId }
                if let item = exact.count == 1 ? exact.first : (set.count == 1 ? set.first : nil) {
                    do {
                        let ready = try await link.prepare(item)
                        try Task.checkCancellation()
                        let space = try Player.folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
                        guard (space ?? 0) > ready.bytes * 2 + (8 << 20) else { throw Catalog.Problem.lowSpace }
                        staged = try await link.save(ready, chunked: item.length == 0)
                        guard link === pc.link else { return }
                    } catch Catalog.Problem.lowSpace { throw Catalog.Problem.lowSpace }
                    catch { try Task.checkCancellation() }
                }
            }
            if staged == nil {
                var sources = MirrorRestore.Batch()
                staged = try await sources.choose { source in
                    try await MirrorRestore.downloadForRoom(song, source: source)
                }
            }
            guard let url = staged, !Task.isCancelled, room.automatic, room.phase == .live,
                  room.needed?.hash == song.hash, player.following, !failed else { return }
            receive([url])
            staged = nil
        } catch Catalog.Problem.lowSpace { player.error = PCText.space }
        catch { /* The room keeps the manual osu! download and import action. */ }
    }
    private func download(_ song: RestoreTrack) {
        guard downloading == nil, !busy, !failed, let ticket = restored?.ticket else { return }
        downloading = song.id
        Task { @MainActor in
            defer { downloading = nil }
            do {
                var mirrors = MirrorRestore.Batch()
                let result = try await mirrors.choose { source in
                    try await MirrorRestore.download(song, ticket: ticket, source: source)
                }
                receive([result])
            } catch Catalog.Problem.lowSpace { player.error = PCText.space }
            catch { player.error = PCText.failed }
        }
    }
    @State private var remoteCover: UIImage?
    @State private var remotePeaks = [CGFloat]()
    @State private var remoteExpanded = false
    @State private var missingOnly = false
    @State private var query = ""
    @State private var guide = false
    @State private var expanded = false
    @State private var themes = false
    @StateObject private var wallpaper = Wallpaper()
    @Environment(\.scenePhase) private var phase
    @State private var favorites = Favorites()
    @State private var picker = false
    @State private var busy = true
    @State private var progress = ""
    @State private var pending = ImportQueue()
    @State private var started = false
    @State private var failed = false
    private let pink = Color(red: 1, green: 0.50, blue: 0.67)
    private var indexURL: URL { Player.folder.appendingPathComponent("library.json") }

    private func show(_ value: Int) {
        onlyLikes = false; order = 0
        if list != value { missingOnly = false }
        list = value
        query = ""
        var bits = [String: Int]()
        let localIndex = Catalog.Index(catalog.music)
        for row in catalog.music {
            if let file = row.file { bits[file, default: 0] |= (row.modes ?? 0) & 15 }
        }
        if let source = pc.library {
            for item in source.songs {
                if let file = localIndex.resolve(item.reference).file { bits[file, default: 0] |= (item.modes ?? 0) & 15 }
            }
        } else if let saved = restored, !offlineIndexKey.isEmpty, saved.ticket == RestoreList.identity() {
            for item in saved.songs {
                if let file = localIndex.resolve(item.reference).file { bits[file, default: 0] |= (item.modes ?? 0) & 15 }
            }
        }
        modeBits = bits
        if value >= 0 { modesOpen = false; mode = 0 }
        var remote = [Song: PCSong]()
        var displayed: [Song]
        if catalog.lists.indices.contains(value) {
            let index = Catalog.Index(catalog.music)
            displayed = catalog.lists[value].songs.map(index.resolve)
            if !displayed.contains(where: { $0.file == nil }) { missingOnly = false }
        } else {
            var seen = Set<String>()
            displayed = catalog.music.filter { song in
                guard let file = song.file, seen.insert(file).inserted else { return false }
                if value == -3 { return (player.plays[file] ?? 0) > 0 }
                return value != -2 || favorites.files.contains(file)
            }
            if value == -3 { displayed.sort { player.plays[$0.file ?? "", default: 0] > player.plays[$1.file ?? "", default: 0] } }
        }
        var offers = [Song: RestoreTrack]()
        if value == -4 {
            // Only indexed local recordings belong here. Never merge PC streams or mirror offers.
            rows = displayed; remoteRows = [:]; mirrors = [:]; return
        }
        if pc.library == nil, !offlineIndexKey.isEmpty, let saved = restored, saved.ticket == RestoreList.identity() {
            let local = Catalog.Index(catalog.music)
            if value == -1 {
                for item in saved.songs {
                    let ref = item.reference
                    guard local.resolve(ref).file == nil, offers[ref] == nil else { continue }
                    offers[ref] = item
                    displayed.append(ref)
                }
            } else if value >= 0 {
                var byMap = [String: RestoreTrack]()
                for item in saved.songs {
                    if let map = item.mapId { byMap[String(item.setId) + "/" + String(map)] = item }
                }
                for song in displayed where song.file == nil {
                    if let set = song.setId, let map = song.mapId {
                        offers[song] = byMap[String(set) + "/" + String(map)]
                    }
                }
            }
        } else if let source = pc.library {
            let local = Catalog.Index(catalog.music)
            let likes = Set(source.groups.first(where: { $0.name == "♥" })?.ids ?? [])
            var indexed = [String: PCSong]()
            for item in source.songs {
                let ref = item.reference
                guard local.resolve(ref).file == nil else { continue }
                if value == -1 || (value == -2 && likes.contains(item.id)) {
                    if remote[ref] == nil { displayed.append(ref) }
                    remote[ref] = item
                } else if let set = item.setId, let map = item.mapId {
                    indexed[String(set) + "/" + String(map)] = item
                }
            }
            if value >= 0 {
                for song in displayed where song.file == nil {
                    if let set = song.setId, let map = song.mapId {
                        remote[song] = indexed[String(set) + "/" + String(map)]
                    }
                }
            }
        }
        rows = displayed
        remoteRows = remote
        mirrors = offers
    }

    private func receive(_ urls: [URL]) {
        guard !failed else { return }
        pending.enqueue(urls)
        let batch = pending.take(whenReady: !busy && !backupOpen)
        guard !batch.isEmpty else { return }
        if let file = batch.first(where: { $0.pathExtension.lowercased() == "wavecopy" }) {
            pending.enqueue(batch.filter { $0 != file })
            backupFile = file
            backupOpen = true
            return
        }
        progress = ""
        busy = true
        let dest = indexURL, original = catalog
        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                for file in batch where file.deletingLastPathComponent().standardizedFileURL == PCTransport.staging.standardizedFileURL {
                    try? FileManager.default.removeItem(at: file)
                }
            }
            var updated = original
            let count: Int?
            let lowSpace: Bool
            do {
                count = try updated.importBatch(batch, folder: Player.folder, destination: dest) { value in
                    DispatchQueue.main.async { progress = value }
                }
                lowSpace = false
            } catch {
                switch error {
                case Catalog.Problem.lowSpace, CocoaError.fileWriteOutOfSpace: lowSpace = true
                default: lowSpace = false
                }
                count = nil
                updated = (try? JSONDecoder().decode(Catalog.self, from: Data(contentsOf: dest))) ?? original
            }
            let value = updated, index = RoomLibrary(updated.music)
            let importedLikes = value.matchedDesktopLikes()
            DispatchQueue.main.async {
                catalog = value
                favorites.mergeDesktop(importedLikes)
                room.library = index
                player.refreshArt()
                show(value.lists.count > original.lists.count ? value.lists.count-1 : list)
                busy = false
                guard let count else {
                    player.error = lowSpace
                        ? L("Импорт остановлен. Освободи место и выбери карты снова.", "Import stopped. Free up space and select the maps again.")
                        : L("Ошибка сохранения библиотеки", "Could not save your library")
                    return
                }
                if count > 0 {
                    player.error = L("Пропущено · {n}. Проверь доступ к папке, формат карт и аудио.", "Skipped · {n}. Check folder access, beatmap and audio formats.")
                        .replacingOccurrences(of: "{n}", with: String(count))
                }
            }
        }
    }

    @ViewBuilder private func heart(_ song: Song?, compact: Bool = false) -> some View {
        if let file = song?.file {
            let liked = favorites.files.contains(file)
            Button {
                favorites.toggle(file)
                if list == -2 {
                    let filter = query
                    show(-2)
                    query = filter
                }
            } label: {
                WaveGlyph(liked ? "liked" : "heart",compact ? 19 : 27)
                    .foregroundStyle(liked ? pink : Color.secondary)
                    .frame(width: compact ? 35 : 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.borderless)
            .accessibilityLabel(liked ? L("Убрать из избранного", "Remove from favorites") : L("В избранное", "Add to favorites"))
        }
    }

    private var capsule: some View {
        HStack(spacing: 0) {
            Button { expanded = true } label: {
                VStack(spacing: 1) {
                    Text(player.current?.title ?? "").font(.system(size: 13, weight: .semibold))
                    Text(player.current?.artist ?? "").font(.system(size: 11)).foregroundStyle(.secondary)
                }.lineLimit(1).frame(maxWidth: .infinity, minHeight: 44).padding(.leading, 12).contentShape(Rectangle())
            }.accessibilityHint(L("Открыть плеер", "Open player"))
            Button { player.skip(-1) } label: {
                Image(systemName: "backward.end.fill").frame(width: 35, height: 44).contentShape(Rectangle())
            }.disabled(!player.canSkip)
            Button { player.playing ? player.pause() : player.resume() } label: {
                Image(systemName: player.playing ? "pause.fill" : "play.fill")
                    .foregroundStyle(.black).frame(width: 32, height: 32).background(pink, in: Circle())
                    .frame(width: 38, height: 44).contentShape(Rectangle())
            }
            Button { player.skip(1) } label: {
                Image(systemName: "forward.end.fill").frame(width: 35, height: 44).contentShape(Rectangle())
            }.disabled(!player.canSkip)
            heart(player.current, compact: true).font(.system(size: 16))
                .frame(width: 44).padding(.trailing, 12)
        }.buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
            .frame(minHeight: 48)
            .background(Color(red: 0.14, green: 0.13, blue: 0.17).opacity(0.96), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 0.7).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
    }

    @AppStorage("vinylStyle") private var vinyl = false
    @AppStorage("desktopStyle") private var desktop = WaveDesign.initialDesktop
    private var style: Binding<String> {
        Binding(get: { desktop ? "Desktop" : (vinyl ? "Vinyl" : "Classic") }, set: {
            desktop = $0 == "Desktop"
            vinyl = $0 == "Vinyl"
        })
    }
    @AppStorage("skipWelcome") private var skipWelcome = false
    @Environment(\.openURL) private var browser
    @State private var preferences = false
    @State private var previewIntro = false
    @State private var loginFromIntro = false

    @State private var sampleDownloads = false
    private var needsIntro: Bool {
        !busy && !failed && room.wire == nil && (previewIntro || (!skipWelcome && catalog.music.isEmpty && pc.saved?.allowed != true))
    }
    private func scanCode() {
        pc.scanOnOpen = true
        pc.open = true
    }
    private var intro: some View {
        WelcomeScreen(paired: pc.saved?.allowed == true, account: room.profile == nil ? L("Войти через osu!", "Sign in with osu!") : PCText.cloud_music,
                      login: {
                          if room.profile != nil { pc.open = true }
                          else if !room.busy { loginFromIntro = true; Task { await room.login(browser) } }
                      }, files: { previewIntro = false; picker = true }, scan: scanCode, skip: {
                          if !previewIntro { skipWelcome = true }
                          previewIntro = false
                      })
    }
    @State private var showSearch = false
    @State private var backupOpen = false
    @State private var backupFile: URL?
    @State private var settingsQuery = ""
    @State private var preferenceDetail: Int?
    @AppStorage("introStyle") private var introStyle = 0
    @AppStorage("waveAnalysis") private var analyze = true
    private var capacity: String {
        guard let bytes = try? Player.folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity else { return "" }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes),countStyle: .file) + " " + PCText.free.lowercased()
    }
    private func matchesSetting(_ label: String) -> Bool {
        !showSearch || settingsQuery.isEmpty || label.localizedCaseInsensitiveContains(settingsQuery)
    }
    @ViewBuilder private func option(_ title: String, _ icon: String, _ value: String = "", _ action: @escaping () -> Void) -> some View {
        if matchesSetting(title) {
            Button(action: action) { WaveSetting(title: title, icon: icon, value: value) }
                .overlay(alignment: .bottom) { Divider().padding(.horizontal,15) }
        }
    }
    @State private var openWallpaper = false
    private var preferenceSheet: some View {
        VStack(spacing: 20) {
            switch preferenceDetail {
            case 0:
                Text(L("Звук и хитсаунды", "Sound and hitsounds"))
                Text(L("Микшер", "Mixer") + " · " + String(Int(player.gain*100)) + "%")
                Slider(value: $player.gain,in: 0...1)
            case 1:
                Text(L("Оформление", "Appearance"))
                HStack(spacing: 8) {
                    ForEach(["Desktop","Classic","Vinyl"], id: \.self) { name in
                        Button { style.wrappedValue = name } label: {
                            ThemeSample(name: name, selected: style.wrappedValue == name,
                                        wallpaper: wallpaper.image, art: player.artwork ?? remoteCover, songs: catalog.music)
                        }.buttonStyle(.plain)
                    }
                }.frame(maxWidth: 610)
                if vinyl {
                    Picker("Vinyl",selection: $introStyle) {
                        Text("Vinyl").tag(0); Text("Outline").tag(1); Text("Soft").tag(2)
                    }.pickerStyle(.segmented)
                } else if !desktop {
                    Button { openWallpaper = true; preferenceDetail = nil } label: { Label(L("Свои обои", "Custom wallpaper"), systemImage: "photo.on.rectangle") }.accessibilityHint(L("Обои", "Wallpaper"))
                }
                Button(L("Стартовый экран", "Start screen")) { preferenceDetail = nil; preferences = false; previewIntro = true }
                    .disabled(busy || failed || room.wire != nil)
            case 2:
                Text(L("Хранилище", "Storage"))
                Text(capacity)
                Text(L("Все треки", "All tracks") + " · " + String(catalog.music.count))
            default:
                Text(L("Производительность", "Performance"))
                Toggle(L("Анализ аудио", "Audio analysis"),isOn: $analyze)
            }
        }.font(WaveDesign.font(15,685)).padding()
    }
    @State private var supporter = false
    private var settingsPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Button { preferences = false; showSearch = false } label: { WaveGlyph("left",23).frame(width: 44,height: 44) }.foregroundStyle(pink)
                Spacer()
                Text(L("Настройки", "Settings")).font(WaveDesign.font(19,700)).tracking(-0.7)
                Spacer()
                Button { showSearch.toggle(); settingsQuery = "" } label: { WaveGlyph("search").frame(width: 44,height: 44) }.foregroundStyle(WaveDesign.muted)
            }.frame(height: 54).padding(.horizontal,10)
            if showSearch { WaveSearch(query: $settingsQuery).padding(.horizontal,21) }
            ScrollView {
                VStack(spacing: 16) {
                    Button(action: account) {
                        HStack(spacing: 12) {
                            avatar(47)
                            VStack(alignment: .leading,spacing: 0) {
                                Text(room.profile?.username ?? L("Войти через osu!", "Sign in with osu!")).font(WaveDesign.font(19,700)).tracking(-0.7)
                                if supporter { Text("♥  osu!wave Supporter").font(WaveDesign.font(12,700)).foregroundStyle(pink) }
                                else { Text(L("Профиль osu!", "osu! profile")).font(WaveDesign.font(12)).foregroundStyle(WaveDesign.muted) }
                            }
                            Spacer()
                            WaveGlyph("right",16).foregroundStyle(WaveDesign.muted)
                        }.padding(15).background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 17))
                    }.disabled(room.wire != nil || busy || failed)
                    .task(id: room.profile?.id) {
                        supporter = false
                        guard let token = RoomLogin.cloud() else { return }
                        var req = URLRequest(url: URL(string:"https://connect.osuwave.app/api/support")!, timeoutInterval:8)
                        req.setValue("Bearer "+token, forHTTPHeaderField:"Authorization")
                        if let (bytes,response) = try? await URLSession.shared.data(for:req),
                           (response as? HTTPURLResponse)?.statusCode == 200,
                           let obj = try? JSONSerialization.jsonObject(with:bytes) as? [String:Any],
                           token == RoomLogin.cloud(), !Task.isCancelled {
                            supporter = obj["supporter"] as? Bool == true
                        }
                    }
                    WaveGroup(title: L("Подключения", "Connections")) {
                        option("osu!wave Connect","phone",pc.saved?.allowed == true ? L("Подключено", "Connected") : "") { pc.open = true }
                            .disabled(room.wire != nil || busy || failed)
                        option(L("Комната", "Room"),"headphones") { room.open = true }
                    }
                    WaveGroup(title: L("Плеер", "Player")) {
                        option(L("Библиотека и импорт", "Library and import"),"library") { picker = true }.disabled(busy || failed)
                        option(L("Звук и хитсаунды", "Sound and hitsounds"),"sliders") { preferenceDetail = 0 }
                        option(L("Оформление", "Appearance"),"palette") { preferenceDetail = 1 }
                        option(L("Резервная копия", "Library backup"),"folder") { backupOpen = true }.disabled(busy || failed)
                        option(L("Хранилище", "Storage"),"drive",capacity) { preferenceDetail = 2 }
                        option(L("Производительность", "Performance"),"bars") { preferenceDetail = 3 }
                    }
                    WaveGroup(title: L("Приложение", "Application")) {
                        option(L("Поддержать автора", "Support the creator"),"heart") {
                            let lang = WaveLanguage.current
                            let prefix = ["ru","ja"].contains(lang) ? lang+"/" : ""
                            if let url = URL(string:"https://tohrumeow.github.io/osu-wave/"+prefix+"support/") { browser(url) }
                        }
                        if matchesSetting(L("Язык", "Language")) {
                            Menu {
                                Picker(L("Язык", "Language"), selection: $language) {
                                    Text(L("Как в системе", "System")).tag(WaveLanguage.initial)
                                    ForEach(WaveLanguage.options, id: \.0) { item in Text(verbatim: item.1).tag(item.0) }
                                }
                            } label: {
                                WaveSetting(title: L("Язык", "Language"), icon: "globe",
                                            value: language == WaveLanguage.initial ? L("Как в системе", "System") :
                                                (WaveLanguage.options.first { $0.0 == WaveLanguage.current }?.1 ?? ""))
                            }
                        }
                        #if TESTFLIGHT_INTERNAL || SIDELOAD_PREVIEW
                        HStack {
                            #if SIDELOAD_PREVIEW
                            Text("SideStore · Sideloadly")
                            #else
                            Text("TestFlight")
                            #endif
                            Spacer()
                            Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
                        }.padding(.horizontal,16).frame(minHeight: 50)
                        #else
                        option(L("Обновления", "Updates"),"refresh",Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") {
                            if let url = URL(string: "https://github.com/tohrumeow/osu-wave/releases") { browser(url) }
                        }
                        #endif
                        option(L("Помощь и о приложении", "Help and about"),"help") { guide = true }
                    }
                }.padding(.horizontal,21).padding(.vertical,10)
            }.compatHiddenIndicators()
        }.buttonStyle(.plain).foregroundStyle(.white)
    }

    @State private var order = 0
    @State private var filterOpen = false
    @State private var onlyLikes = false
    private func avatar(_ edge: CGFloat) -> some View {
        ZStack {
            Circle().fill(.white.opacity(0.06))
            WaveGlyph("user",edge*0.52)
            if let id = room.profile?.id {
                AsyncImage(url: URL(string: "https://a.ppy.sh/\(id)")) { image in
                    image.resizable().scaledToFill()
                } placeholder: { Color.clear }
            }
        }.frame(width: edge, height: edge).clipShape(Circle())
    }
    private func account() {
        if let id = room.profile?.id, let url = URL(string: "https://osu.ppy.sh/users/\(id)") { browser(url) }
        else if !room.busy { Task { await room.login(browser) } }
    }
    private func sidebar(tablet: Bool = false, compact: Bool = false) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: tablet ? 6 : 3) {
                if #available(iOS 16.0, *) {
                    ViewThatFits(in: .horizontal) {
                        WaveBrand().fixedSize()
                        HStack(spacing: 6) {
                            WaveDesign.graphic("wave_logo").resizable().frame(width: 28, height: 28)
                            Text("osu!wave").font(WaveDesign.font(19,800)).tracking(-0.9)
                        }.fixedSize()
                        WaveDesign.graphic("wave_logo").resizable().frame(width: 32, height: 32)
                            .accessibilityLabel("osu!wave")
                    }
                } else {
                    WaveDesign.graphic("wave_logo").resizable().frame(width: 32, height: 32)
                        .accessibilityLabel("osu!wave")
                }
                if tablet {
                    Divider().frame(height: 19).padding(.leading, 5)
                } else {
                    Spacer(minLength: 0)
                }
                WaveSocialLinks()
                if tablet {
                    Button { picker = true } label: { WaveGlyph("folder", 19).frame(width: 44, height: 44) }
                        .accessibilityLabel(L("Импортировать файлы", "Import files"))
                        .disabled(busy || failed).foregroundStyle(WaveDesign.copy)
                    Button { pc.open = true } label: {
                        HStack(spacing: 7) { WaveGlyph("phone", 18); Text("Connect").font(WaveDesign.font(14, 730)) }
                            .frame(height: 36).padding(.horizontal, 12)
                            .background(pink.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(pink.opacity(0.33)))
                    }.disabled(room.wire != nil || busy || failed)
                }
                if tablet { Spacer(minLength: 4) }
                Button { room.open = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "headphones").font(.system(size: 18))
                        if tablet && !compact { Text(L("Комната", "Room")) }
                    }.frame(minWidth: 42, minHeight: 44).foregroundStyle(room.wire == nil ? WaveDesign.copy : pink)
                }.accessibilityLabel(L("Комната", "Room")).accessibilityIdentifier("room.open")
                if tablet {
                    Button { preferences = true } label: {
                        HStack(spacing: 7) {
                            WaveGlyph("gear", 18)
                            Text(L("Настройки", "Settings")).foregroundStyle(.white)
                        }.padding(.horizontal, 10).frame(height: 35)
                            .background(pink.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(pink.opacity(0.25)))
                    }
                    Button { preferenceDetail = 1 } label: {
                        HStack(spacing: 7) {
                            WaveGlyph("palette", 18)
                            if !compact { Text(L("Оформление", "Appearance")) }
                        }.foregroundStyle(WaveDesign.copy).padding(.horizontal, 6).frame(height: 44)
                    }.accessibilityLabel(L("Оформление", "Appearance")).accessibilityIdentifier("themes.open")
                } else {
                    Button { preferences = true } label: {
                        WaveGlyph("gear").frame(width: 39, height: 39).background(.white.opacity(0.043),in: Circle()).overlay(Circle().strokeBorder(.white.opacity(0.082)))
                    }.foregroundStyle(.white).accessibilityLabel(L("Настройки", "Settings"))
                }
                Button(action: account) {
                    HStack(spacing: 7) {
                        if tablet && !compact, let name = room.profile?.username {
                            Text(name).font(WaveDesign.font(13, 650)).lineLimit(1).foregroundStyle(.white).frame(maxWidth: 94)
                        }
                        avatar(tablet ? 31 : 36)
                    }
                }
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel(room.profile?.username ?? L("Войти через osu!", "Sign in with osu!"))
                .disabled(room.wire != nil || busy || failed)
            }.font(WaveDesign.font(13, 670)).lineLimit(1).minimumScaleFactor(0.75).frame(height: tablet ? 59 : 54)
            #if !TESTFLIGHT_INTERNAL && !SIDELOAD_PREVIEW
            UpdateBanner()
            #elseif DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("--preview-update") { UpdateBanner() }
            #endif
            if let wire = room.wire {
                Button { room.open = true } label: {
                    HStack(spacing: 8) {
                        Circle().fill(room.phase == .live ? pink : Color.secondary).frame(width: 7, height: 7)
                        Image(systemName: "headphones")
                        Text(room.phase == .live ? L("Слушаем вместе", "Listening together") : L("Комната", "Room")).bold()
                        if tablet { Text(room.phase == .live ? "2/2" : "1/2").monospacedDigit() }
                        if room.phase == .request { Text(L("Впустить?", "Admit?")) }
                        else if room.missing { Text(L("Нет карты", "Missing map")) }
                        else if let other = wire.other { Text(verbatim: other.username).foregroundStyle(.secondary) }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }.font(.subheadline).lineLimit(1).padding(.horizontal, 12).frame(height: 40)
                        .background(pink.opacity(0.105), in: RoundedRectangle(cornerRadius: tablet ? 0 : 12))
                }
            }
        }
    }
    private var library: some View {
        let missing = list < 0 ? 0 : rows.filter { $0.file == nil && remoteRows[$0] == nil }.count
        let matches = query.isEmpty ? rows : rows.filter { ($0.artist + " " + $0.title).localizedCaseInsensitiveContains(query) }
        let filtered = missingOnly ? matches.filter { $0.file == nil && remoteRows[$0] == nil } : matches
        var visible = onlyLikes ? filtered.filter { favorites.files.contains($0.file ?? "") } : filtered
        if mode != 0 && list < 0 {
            visible = visible.filter { row in
                let mask = row.file.flatMap { modeBits[$0] } ?? remoteRows[row]?.modes ?? mirrors[row]?.modes ?? 0
                return mask & mode != 0
            }
        }
        if order == 1 { visible.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }
        if order == 2 { visible.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedDescending } }
        return VStack(spacing: 0) {
            Menu {
                Button(L("Все треки", "All tracks")) { order = 0 }
                Button("A → Z") { order = 1 }
                Button("Z → A") { order = 2 }
            } label: {
                HStack {
                    Text(list < 0 ? L("Библиотека", "Library") : catalog.lists[list].displayName)
                        .font(WaveDesign.font(28,700)).tracking(-1.12).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer()
                    WaveGlyph("sort").foregroundStyle(WaveDesign.muted)
                }.frame(minHeight: 33)
            }
            if pc.saved?.allowed == true {
                HStack(spacing: 6) {
                    Circle().fill(offlineIndexKey.isEmpty ? Color(red: 0.5,green: 0.89,blue: 0.7) : WaveDesign.muted).frame(width: 6,height: 6)
                    Text(offlineIndexKey.isEmpty ? L("Подключено через osu!wave Connect", "Paired with osu!wave Connect") : PCText.cloud_music)
                }.font(WaveDesign.font(12,620)).foregroundStyle(WaveDesign.copy)
                    .frame(maxWidth: .infinity,minHeight: 17,alignment: .leading).padding(.top,6)
            }
            WaveSearch(query: $query,options: { filterOpen = true }).padding(.top,15).padding(.bottom,9)
                .confirmationDialog(L("Все треки", "All tracks"),isPresented: $filterOpen) {
                    Button(L("Все треки", "All tracks")) { onlyLikes = false }
                    Button(L("Любимые", "Favorites")) { onlyLikes = true }
                }
            if list < 0 {
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 0) {
                    libraryTab(L("Все", "All"), -1)
                    Spacer(minLength: 4)
                    libraryTab(L("Любимые", "Favorites"), -2)
                    Spacer(minLength: 4)
                    libraryTab(L("Скачанные", "Downloaded"), -4)
                    Spacer(minLength: 4)
                    libraryTab(PCText.cloud_top, -3)
                }.fixedSize(horizontal: true, vertical: false) }.padding(.bottom,5)
            }
            if list < 0 && modesOpen { modeButtons }
            if busy || pc.refreshingCatalog || (pc.working && pc.library == nil) {
                HStack(spacing: 10) {
                    ProgressView().tint(pink)
                    Text(busy ? (progress.isEmpty ? L("Читаем библиотеку…", "Reading library…") : progress) : L("Обновляем с ПК…", "Syncing from PC…"))
                        .font(.subheadline).monospacedDigit().lineLimit(1)
                    Spacer()
                }.padding(.vertical,6)
            }
            else if list >= 0 {
                HStack {
                    if missingOnly {
                        Text(L("Нет карты · ", "Missing · ") + String(visible.count))
                    } else {
                        Text(L("Доступно ", "Available ") + String(matches.filter { $0.file != nil || remoteRows[$0] != nil }.count) + " / " + String(matches.count))
                    }
                    Spacer()
                    if missing > 0 {
                        Button(missingOnly ? L("Показать все", "Show all") : L("Нет карты · ", "Missing · ") + String(missing)) {
                            missingOnly.toggle()
                        }
                    }
                }.font(.subheadline).foregroundStyle(.secondary)
            }
            if visible.isEmpty {
                if busy || pc.refreshingCatalog || (pc.working && pc.library == nil) { Spacer() }
                else if mode != 0 { Spacer(); Text(L("Нет карт этого режима", "No maps in this mode")).foregroundStyle(.secondary); Spacer() }
                else if catalog.music.isEmpty && list == -1 && query.isEmpty && !busy && !failed {
                    ScrollView {
                        VStack(spacing: 12) {
                            if pc.saved?.allowed != true { Button(PCText.qr, action: scanCode).buttonStyle(.bordered) }
                            if pc.saved?.allowed != true { Text(PCText.guide + " " + PCText.hint).font(.footnote) }
                            if RestoreList.exists && PairedPC.read()?.allowed == true {
                                Button(PCText.restore) { pc.open = true }
                            }
                            Button(room.profile == nil ? L("Войти через osu!", "Sign in with osu!") : PCText.cloud_music) { pc.open = true }
                            Button(PCText.cloud_zip + " · .osz / .zip") { picker = true }
                            Text(PCText.cloud_terms).font(.caption).foregroundStyle(.secondary)
                        }.multilineTextAlignment(.center).padding()
                    }.disabled(room.wire != nil)
                } else {
                Spacer()
                Text(!rows.isEmpty ? L("Нет совпадений", "No results") : list == -2 ? L("Нажми ♡ рядом с треком или в плеере", "Tap ♡ next to a track or in the player") : PCText.empty)
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                Spacer()
                }
            } else {
                List(visible.indices, id: \.self) { i in
                    let song = visible[i]
                    let remote = remoteRows[song]
                    let mirror = mirrors[song]
                    let active = remote.map { $0.id == pc.current?.id } ?? (pc.current == nil && song.file != nil && song.file == player.current?.file)
                    HStack(spacing: 0) {
                        Button {
                            if player.following { room.pick(remote?.reference ?? song) }
                            else if let remote {
                                pc.stop()
                                pc.play(remote, ms: 0, on: true, local: player)
                            } else if song.file != nil { pc.stop(); player.start(visible, at: i) }
                            else if let mirror { chosenMirror = mirror }
                            else if !busy && !failed { picker = true }
                        } label: {
                            HStack(spacing: 12) {
                                SongThumbnail(file: song.file, title: song.title, remote: remote, connection: pc.link)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(song.title).font(WaveDesign.font(15,730)).foregroundStyle(active ? pink : Color.white)
                                    Text((remote != nil ? L("С ПК", "From PC") + " · " : song.file == nil && mirror == nil ? L("Нет карты · ", "Missing map · ") : "") + song.artist)
                                        .font(WaveDesign.font(12.5,570)).foregroundStyle(WaveDesign.muted)
                                }
                            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if let file = song.file { TrackDuration(file: file,known: player.lengths[file]) }
                        if let remote {
                            Button { pc.save([remote], receive: receive) } label: {
                                WaveGlyph("import",19).frame(width: 39,height: 44)
                            }.buttonStyle(.borderless).accessibilityLabel(PCText.save).disabled(pc.working)
                        } else if let mirror {
                            Button { chosenMirror = mirror } label: {
                                if downloading == mirror.id { ProgressView() }
                                else { WaveGlyph("import",19).frame(width:39,height:44) }
                            }.buttonStyle(.borderless).accessibilityLabel(PCText.saveone).disabled(downloading != nil || busy || failed)
                        } else { heart(song, compact: true) }
                        Menu {
                            Button(L("Открыть плеер", "Open player")) {
                                if !active { pc.stop(); player.start(visible, at: i) }
                                if player.current != nil { expanded = true }
                            }.disabled(song.file == nil || player.following)
                            Button(L("С ПК", "From PC")) { pc.open = true }.disabled(room.wire != nil || busy || failed)
                        } label: { WaveGlyph("dots",21).foregroundStyle(WaveDesign.muted).frame(width: 29, height: 44) }
                    }.listRowBackground(RoundedRectangle(cornerRadius: 13).fill(active ? pink.opacity(0.067) : Color.clear)).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 7.5, leading: 10, bottom: 7.5, trailing: 6))
                }.listStyle(.plain).compatHiddenListBackground().padding(.horizontal,-10)
            }
        }
    }

    @ViewBuilder private func mini(_ edge: CGFloat) -> some View {
        if let remote = pc.current {
            pcControls(remote)
        } else if let song = player.current {
            HStack(spacing: 0) {
                Button { expanded = true } label: {
                    HStack {
                        Jacket(image: player.artwork ?? fallbackCover(song.title), edge: 47)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title).font(WaveDesign.font(14,770))
                            Text(song.artist).font(.caption).foregroundStyle(.secondary)
                        }.lineLimit(1)
                        Spacer()
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                heart(song, compact: true)
                Button { player.playing ? player.pause() : player.resume() } label: {
                    WaveGlyph(player.playing ? "pause" : "play",23).frame(width: 34,height: 44)
                }
                Button { player.skip(1) } label: { WaveGlyph("next",21).frame(width: 34,height: 44) }
                    .disabled(!player.canSkip)
            }.foregroundStyle(.white).padding(.horizontal,11).frame(height: 69)
                .background {
                    if vinyl { Color(red: 48/255,green: 41/255,blue: 47/255) }
                    else { LinearGradient(colors: [Color(red: 53/255,green: 41/255,blue: 67/255),Color(red: 36/255,green: 33/255,blue: 41/255)],startPoint: .leading,endPoint: .trailing) }
                }
                .overlay(alignment: .bottomLeading) {
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        ProgressView(value: max(0, min(1, player.elapsed / max(1, player.length)))).tint(pink)
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 17)).overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.1)).allowsHitTesting(false))
        }
    }

    private var modeButtons: some View {
        let options = [0,1,8,4,2]
        let titles = [L("Все режимы", "All modes"), "osu!", "osu!mania", "osu!catch", "osu!taiko"]
        return HStack(spacing: 6) {
            ForEach(options.indices, id: \.self) { i in
                let chosen = mode == options[i]
                Button { mode = options[i] } label: {
                    LibraryModeGlyph(bit: options[i]).frame(width: 23, height: 23)
                        .foregroundStyle(chosen ? pink : WaveDesign.copy)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(chosen ? pink.opacity(0.15) : Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
                }.accessibilityLabel(Text(titles[i])).accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }.padding(.bottom,6)
    }
    private func libraryTab(_ name: String, _ id: Int) -> some View {
        Button {
            if id == -1 {
                if list != -1 { let search = query; show(id); query = search; modesOpen = true }
                else { modesOpen.toggle() }
            } else { show(id) }
        } label: {
            HStack(spacing: 6) {
                if id == -2 { WaveGlyph("heart",15) }
                if id == -1 && mode != 0 { LibraryModeGlyph(bit: mode).frame(width: 16, height: 16) }
                Text(name).font(WaveDesign.font(13,720)).lineLimit(1).minimumScaleFactor(0.72)
                if id == -1 { Image(systemName: modesOpen ? "chevron.up" : "chevron.down").font(.caption2) }
            }
                .foregroundStyle(list == id ? pink : WaveDesign.muted).padding(.horizontal,8).frame(minHeight: 40)
                .background(list == id ? pink.opacity(0.14) : Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        }
    }
    private func navItem(_ title: String, _ icon: String, _ selected: Bool = false, horizontal: Bool) -> some View {
        return FlexStack(horizontal: horizontal, across: 6, down: 6) {
            WaveGlyph(icon, horizontal ? 16 : 21)
            Text(title).font(WaveDesign.font(horizontal ? 13 : 11, 700)).lineLimit(1).minimumScaleFactor(0.7)
        }.foregroundStyle(selected ? pink : WaveDesign.muted).frame(maxWidth: .infinity, minHeight: horizontal ? 50 : 58)
            .overlay(alignment: .bottom) {
                if horizontal && selected { pink.frame(height: 2) }
            }
    }
    private func navigation(horizontal: Bool = false) -> some View {
        HStack(spacing: 0) {
            Button { show(-1) } label: { navItem(L("Библиотека", "Library"), "library", list < 0, horizontal: horizontal) }
            Button { gallery = true } label: { navItem(L("Плейлисты", "Playlists"), "playlists", list >= 0, horizontal: horizontal) }
            Button { pc.open = true } label: { navItem(L("С ПК", "From PC"), "pc", horizontal: horizontal) }
                .disabled(room.wire != nil || busy || failed)
        }
    }

    private func pcControls(_ song: PCSong) -> some View {
        HStack(spacing: 4) {
            Button { remoteExpanded = true } label: {
                Jacket(image: remoteCover,edge:44)
            }.buttonStyle(.plain).accessibilityLabel(L("Открыть плеер", "Open player"))
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).font(WaveDesign.font(15,740))
                Text(song.artist).font(.caption).foregroundStyle(.secondary)
                if pc.duration > 0 {
                    Slider(value: Binding(get: { min(pc.duration,pc.seconds) }, set: pc.seek), in: 0...max(1,pc.duration))
                        .disabled(pc.control)
                }
            }.lineLimit(1).frame(maxWidth: .infinity,alignment: .leading)
            StreamMixerButton(player: player).disabled(pc.meter == nil)
            Button { pc.toggle() } label: { WaveGlyph(pc.playing ? "pause" : "play").frame(width:44,height:44) }.disabled(pc.control || !pc.ready)
            Button { pc.stop() } label: { Image(systemName:"xmark").frame(width:34,height:44) }
        }.padding(10).background(.white.opacity(0.07),in: RoundedRectangle(cornerRadius: 16))
    }

    private func stepRemote(_ offset: Int) {
        guard !pc.control, let song = pc.current else { return }
        let queue = rows.compactMap { remoteRows[$0] }
        guard !queue.isEmpty, let i = queue.firstIndex(where: { $0.id == song.id }) else { return }
        pc.play(queue[(i + offset + queue.count) % queue.count], ms: 0, on: true, local: player)
    }
    @ViewBuilder private var streamTheater: some View {
        if let song = pc.current {
            GeometryReader { geo in
                ScrollView {
                    TrackTheater(size: geo.size, title: song.title, artist: song.artist, image: remoteCover,
                                 playing: pc.playing, canSkip: remoteRows.count > 1 && remoteRows.values.contains { $0.id == song.id },
                                 locked: pc.control || !pc.ready, duration: pc.duration, position: { pc.playhead },
                                 seek: pc.seek, skip: stepRemote, toggle: pc.toggle, mixer: pc.meter == nil ? nil : player) {
                        StreamSpectrum(pc: pc)
                    }.frame(height: max(456,geo.size.height))
                }
            }.tint(pink)
        }
    }

    private func sleeve(_ size: CGFloat) -> some View {
        Button { expanded = true } label: {
            Sleeve(image: player.artwork ?? fallbackCover(player.current?.title ?? ""), edge: size)
        }.buttonStyle(.plain).accessibilityLabel(L("Открыть плеер", "Open player"))
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 760 && geo.size.height >= 510
            ZStack {
                if desktop { VinylSurface(name: "pc_paper") }
                else if vinyl || wallpaper.image == nil || preferences { VinylSurface(name: vinyl ? "vinyl_paper" : "classic_paper") }
                else { wallpaper.backdrop(geo.size).ignoresSafeArea() }
                if preferences { settingsPanel.frame(maxWidth: 680) }
                else if needsIntro { intro }
                else if sampleDownloads { CompatNavigationStack { RestoreView(index: Catalog.Index(catalog.music), receive: receive, cloud: true) } }
                else if wide {
                    VStack(spacing: 0) {
                        sidebar(tablet: true, compact: geo.size.width < 1090).padding(.horizontal,22)
                            .overlay(alignment: .bottom) { Color.white.opacity(0.086).frame(height: 1) }
                        HStack(spacing: 0) {
                            ZStack {
                                if desktop || vinyl || wallpaper.image == nil {
                                    VinylSurface(name: desktop ? (geo.size.height > geo.size.width ? "pc_mobile" : "pc_stage") : vinyl ? "vinyl_hero" : "classic_hero")
                                }
                                if let remote = pc.current {
                                    VStack(spacing: 24) {
                                        Button { remoteExpanded = true } label: {
                                            Sleeve(image: remoteCover ?? fallbackCover(remote.title), edge: min(geo.size.width*0.29,geo.size.height*0.48))
                                        }.buttonStyle(.plain).accessibilityLabel(L("Открыть плеер", "Open player"))
                                        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                                            WaveBars(peaks: remotePeaks, position: pc.playhead, duration: pc.duration, spectrum: false)
                                        }.frame(height: 40)
                                        pcControls(remote)
                                    }.padding(26)
                                } else if player.current != nil {
                                    NowPlaying(player: player, embedded: true, enlarge: { expanded = true }, heart: { heart(player.current) })
                                } else {
                                    Button {
                                        if let i = rows.firstIndex(where: { $0.file != nil }) { player.start(rows,at:i) }
                                        else if let first = pc.library?.songs.first { pc.play(first,ms:0,on:true,local:player) }
                                        else { picker = true }
                                    } label: {
                                        VStack(spacing: 28) {
                                            Sleeve(image: fallbackCover(rows.first?.title ?? ""), edge: geo.size.width * 0.29)
                                            Image(systemName:"play.circle.fill").font(.system(size: 54))
                                        }
                                    }.buttonStyle(.plain)
                                }
                            }.frame(width: geo.size.width * 0.52)
                            VStack(spacing: 12) {
                                navigation(horizontal: geo.size.width >= 930)
                                Divider()
                                library
                            }.padding(.horizontal,18).padding(.top,8)
                                .overlay(alignment: .leading) { Color.white.opacity(0.086).frame(width: 1) }
                        }
                    }
                } else if geo.size.width > geo.size.height && geo.size.width >= 540 {
                    HStack(spacing: 18) {
                        ScrollView {
                            VStack(spacing: 12) {
                                sidebar()
                                navigation()
                                if player.current != nil || pc.current != nil { mini(260) }
                            }
                        }.frame(width: min(300,geo.size.width*0.43))
                        library
                    }.padding(.horizontal,14)
                } else {
                    VStack(spacing: 0) {
                        sidebar().padding(.bottom,12)
                        library
                        if player.current != nil || pc.current != nil { mini(geo.size.width - 44).padding(.horizontal,-7) }
                        navigation().padding(.top,geo.size.height < 630 ? 2 : 12)
                    }.padding(.horizontal,geo.size.width < 370 ? 14 : 21).padding(.bottom,max(0,16-geo.safeAreaInsets.bottom))
                }
            }
        }.tint(pink)
        .environment(\.locale, Locale(identifier: WaveLanguage.resolve(language, preferred: Locale.preferredLanguages)))
        .sheet(isPresented: $gallery, onDismiss: {
            if importingFromGallery { importingFromGallery = false; picker = true }
        }) {
            PlaylistGallery(lists: catalog.lists, index: Catalog.Index(catalog.music), current: list,
                            select: show, add: { importingFromGallery = true })
        }
        .task(id: offlineIndexKey) {
            let key = offlineIndexKey
            let snapshot: RestoreList?
            if key.isEmpty { snapshot = nil }
            else { snapshot = await Task.detached(priority: .utility) { try? RestoreList.load() }.value }
            guard !Task.isCancelled, key == offlineIndexKey else { return }
            restored = snapshot
            let filter = query
            show(list)
            query = filter
        }
        .alert(item: $chosenMirror) { song in
            Alert(title: Text(song.title), message: Text(PCText.notice),
                  primaryButton: .default(Text(PCText.saveone)) { download(song) },
                  secondaryButton: .cancel())
        }
        .onChange(of: pc.library?.version) { _ in
            let filter = query
            show(list)
            query = filter
        }
        .fullScreenCover(isPresented: $remoteExpanded) { streamTheater }
        .task(id: [pc.current?.id, pc.current?.length]) {
            remoteCover = nil
            remotePeaks.removeAll()
            if pc.current == nil { remoteExpanded = false }
            guard let song = pc.current, let link = pc.link, song.length > 0 else { return }
            if let data = try? await link.read("/art/" + String(song.id), limit: 1 << 20), !Task.isCancelled {
                remoteCover = UIImage(data:data)
            }
            if !Task.isCancelled, let data = try? await link.read("/wave/" + String(song.id), limit: 1200),
               data.count == 1200, !Task.isCancelled {
                remotePeaks = data.map { CGFloat($0)/255 }
            }
        }
        .modifier(TransferPrompt(model: pc, receive: receive, active: !pc.open && !expanded && !remoteExpanded && !gallery && !backupOpen))
        .task {
            while !Task.isCancelled {
                if phase == .active, pc.library != nil {
                    if !busy && !failed { await pc.inbox() }
                    if !pc.open { await pc.update(local: player) }
                }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
            }
        }
        .onChange(of: player.following) { following in
            if following && pc.current != nil { pc.stop() }
        }
        .task(id: room.automatic ? room.needed?.hash : nil) { await fetchRoomSong() }
        .sheet(isPresented: $room.open) { RoomView(room: room, player: player).tint(pink) }
        .sheet(isPresented: $pc.open) {
            ConnectView(model: pc, room: room, player: player, index: Catalog.Index(catalog.music), receive: receive).tint(pink)
        }
        .onOpenURL { url in
            if url.isFileURL {
                receive([url])
            } else if url.host == "connect", PCInvite(url.absoluteString) != nil {
                if room.wire == nil && !failed && !pc.working {
                    pc.disconnect()
                    pc.invitation = url.absoluteString
                    pc.open = true
                }
            } else if url.scheme?.lowercased() == "osuwave", url.host == "oauth", room.profile == nil {
                Task {
                    await room.callback(url)
                    if pc.open || loginFromIntro {
                        loginFromIntro = false
                        room.open = false
                        pc.open = true
                        pc.saved = PairedPC.read()
                    }
                }
            }
        }
        .onChange(of: room.profile?.id) { id in
            if id == nil, let saved = pc.saved, saved.owner != 0 {
                pc.disconnect()
                pc.saved = PairedPC.read()
            }
        }
        .onChange(of: busy) { active in
            if !active { receive([]) }
        }
        .sheet(isPresented: Binding(get: { preferenceDetail != nil },set: { if !$0 { preferenceDetail = nil } }), onDismiss: {
            if openWallpaper { openWallpaper = false; themes = true }
        }) { ScrollView { preferenceSheet.tint(pink) }.compatDetents(largeOnly: preferenceDetail == 1) }
        .fullScreenCover(isPresented: $themes) { WallpaperEditor(model: wallpaper).tint(pink) }
        .fullScreenCover(isPresented: $expanded) {
            NowPlaying(player: player, heart: { heart(player.current) }).tint(pink)
        }
        .onChange(of: phase) { value in
            if value == .active { wallpaper.load(); player.refreshArt() }
            if value == .background { wallpaper.image = nil; player.artwork = nil }
        }
        .onAppear {
            wallpaper.load()
            room.player = player
            player.room = room
            guard !started else { return }
            started = true
            let url = indexURL
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try FileManager.default.createDirectory(at: Player.folder, withIntermediateDirectories: true)
                    Catalog.cleanParts(in: Player.folder)
                    let data = FileManager.default.fileExists(atPath: url.path)
                        ? try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url)) : Catalog()
                    let index = RoomLibrary(data.music)
                    let importedLikes = data.matchedDesktopLikes()
                    let resume = Result { try Catalog.FolderImport.pending(Player.folder) }
                    let transferred = PCTransport.pending()
                    DispatchQueue.main.async {
                        catalog = data
                        favorites.mergeDesktop(importedLikes)
                        room.library = index
                        show(-1)
                        pending.enqueue(transferred)
                        switch resume {
                        case .success(let folder):
                            if let folder { pending.enqueue([folder]) }
                        case .failure:
                            player.error = L("Нет доступа к папке. Выбери её снова.", "Folder access expired. Select it again.")
                        }
                        busy = false
                        #if DEBUG && targetEnvironment(simulator)
                        let args = ProcessInfo.processInfo.arguments
                        if args.contains("--preview-play"), !rows.isEmpty, player.current == nil {
                            player.start(rows, at: 0)
                            if args.contains("--preview-connect") {
                                room.previewProfile()
                                pc.open = true
                            }
                            sampleDownloads = args.contains("--preview-downloads")
                            previewIntro = args.contains("--preview-intro")
                            preferences = args.contains("--preview-settings")
                            if args.contains("--preview-themes") { preferenceDetail = 1 }
                            backupOpen = args.contains("--preview-backup")
                            gallery = args.contains("--preview-playlists")
                            expanded = args.contains("--preview-expanded")
                            room.open = args.contains("--preview-room")
                        }
                        #endif
                    }
                } catch {
                    DispatchQueue.main.async {
                        failed = true
                        player.error = L("Ошибка чтения библиотеки. Импорт приостановлен для сохранности данных.", "Could not read the library. Imports are paused to protect your data.")
                        busy = false
                    }
                }
            }
        }
        .sheet(isPresented: $backupOpen, onDismiss: {
            backupFile = nil
            receive([])
        }) {
            BackupPanel(catalog: catalog, likes: favorites.files, plays: player.plays, incoming: backupFile) { result in
                catalog = result.catalog
                favorites.mergeBackup(result.likes, catalog: result.catalog)
                player.restoreCounts(result.plays)
                room.library = RoomLibrary(result.catalog.music)
                player.refreshArt()
                previewIntro = false
                show(-1)
            }.tint(pink)
        }
        .sheet(isPresented: $guide) { Guide().tint(pink) }
        .fileImporter(isPresented: $picker, allowedContentTypes: [.data, .folder], allowsMultipleSelection: true) { result in
            do { receive(try result.get()) }
            catch { player.error = L("Нет доступа к выбранному файлу", "Could not access the selected file") }
        }
        .alert(player.error, isPresented: Binding(get: { !player.error.isEmpty }, set: { if !$0 { player.error = "" } })) {
            Button("OK") { player.error = "" }
        }
    }
}

private struct LibraryModeGlyph: View {
    let bit: Int
    var body: some View {
        ZStack {
            if bit == 0 {
                Image(systemName: "square.grid.2x2.fill").resizable().scaledToFit().padding(2)
            } else {
                Circle().strokeBorder(lineWidth: 2)
                if bit == 1 { Circle().padding(5) }
                if bit == 8 {
                    HStack(spacing: 2) {
                        ForEach(0..<3, id: \.self) { i in Capsule().padding(.vertical, i == 1 ? 0 : 2) }
                    }.padding(5)
                }
                if bit == 4 {
                    Circle().frame(width: 3.5,height: 3.5).offset(x: -4,y: -2)
                    Circle().frame(width: 3.5,height: 3.5).offset(x: 4,y: -2)
                    Circle().frame(width: 3.5,height: 3.5).offset(y: 4)
                }
                if bit == 2 {
                    Circle().strokeBorder(lineWidth: 1.8).padding(4)
                    Capsule().frame(width: 2).padding(.vertical,4)
                }
            }
        }
    }
}
