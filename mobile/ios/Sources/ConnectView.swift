import SwiftUI
import AVFoundation
import VisionKit

enum PCText {
    static var favorites: String { L("Избранное с ПК", "PC favorites") }
    static var cloud_music: String { L("Моя библиотека с ПК", "My PC library") }
    static var cloud_wait: String { L("Войди заново на обоих устройствах и дождись синхронизации на ПК. Можно подключиться по QR.", "Sign in again on both devices and wait for the PC to sync. You can also use QR.") }
    static var cloud_terms: String { L("Для личного прослушивания, как при переносе своего MP3. Выбирай только музыку, которую вправе копировать. По QR аудио передаётся напрямую. Через аккаунт в Supabase хранится список без музыки. Вне дома карта скачивается с hinai или Mino, сохраняется только совпавшее аудио.", "For personal use, like copying your own MP3. Choose only music you may copy. QR transfers audio directly. Account sync stores the song list in Supabase, without audio. Away from home, hinai or Mino downloads the map and only matching audio is kept.") }
    static var cloud_top: String { L("Часто слушаю", "Frequently played") }
    static var pc_select: String { L("Выбрать всё", "Select all") }
    static var pc_unselect: String { L("Снять выбор", "Deselect all") }
    static var pc_local: String { L("На телефоне", "On device") }
    static var pc_no_results: String { L("Ничего не найдено", "No results") }
    static var pc_no_top: String { L("На ПК пока нет истории прослушивания", "No listening history on your PC yet") }
    static var cloud_zip: String { L("Импортировать архив", "Import archive") }
    static var restore: String { L("Восстановить без ПК", "Restore without PC") }
    static var index: String { L("Список для восстановления", "Restore list") }
    static var nothing: String { L("Нет недостающих треков для восстановления.", "No missing tracks to restore.") }
    static var notice: String { L("При загрузке hinai и Mino могут получить ID выбранных карт и твой IP-адрес. Загрузка карт целиком может потратить много трафика. Выбирай только музыку, которую вправе копировать. Сохранится только совпавшее аудио.", "hinai and Mino may receive the selected map IDs and your IP address. Full map downloads can use a lot of data. Only restore music you have permission to copy. Only matching audio is kept.") }
    static var music: String { L("Музыка с ПК", "Music from PC") }
    static var profile: String { L("Мои карты osu!", "My osu! maps") }
    static var discover: String { L("Найти карты на osu!", "Find maps on osu!") }
    static var played: String { L("Часто играю", "Most played") }
    static var sample: String { L("Послушать фрагмент", "Listen to preview") }
    static var getmap: String { L("Скачать на osu!", "Download on osu!") }
    static var how: String { L("Открой скачанную карту в osu!wave, чтобы слушать без интернета.", "Open the downloaded map in osu!wave to listen offline.") }
    static var offline: String { L("Проверь, открыт ли osu!wave на ПК. Скачанные песни доступны на телефоне.", "Check that osu!wave is open on your PC. You can still play saved songs.") }
    static var guide: String { L("На ПК открой Connect и нажми «Подключить телефон». Для первого подключения нужен общий Wi-Fi.", "On your PC, open Connect and select Connect phone. Use the same Wi-Fi the first time.") }
    static var qr: String { L("Подключиться по QR", "Use QR code") }
    static var saveone: String { L("Скачать", "Download") }
    static var empty: String { L("Открой Connect, чтобы слушать музыку с ПК или найти карты osu!.", "Get music from your PC or explore osu! maps in Connect.") }
    static var failed: String { L("Не удалось загрузить музыку. Попробуй ещё раз или открой osu!.", "Could not load music. Try again or open osu!.") }
    static var more: String { L("Ещё", "More") }
    static var direct: String { L("Мой ПК · P2P через интернет", "My PC · P2P over Internet") }
    static var unavailable: String { L("Проверь, включён ли P2P на ПК. Сеть может блокировать прямую связь.", "Check P2P on your PC. This network may block direct connections.") }
    static var find: String { L("Найти ПК по профилю osu!", "Find PC by osu! profile") }
    static var local: String { L("Мой ПК · Wi-Fi / VPN", "My PC · Wi-Fi / VPN") }
    static var remote: String { L("Мой ПК · Интернет", "My PC · Internet") }
    static var forget: String { L("Забыть ПК на телефоне", "Forget PC on this phone") }
    static var missing: String { L("Включи поиск по профилю на ПК и подключись к тому же Wi-Fi.", "Enable profile discovery on your PC and use the same Wi-Fi.") }
    static var hint: String { L("Вставь приглашение с ПК или отсканируй QR камерой.", "Paste your private PC invitation or scan the QR with your camera.") }
    static var confirm: String { L("Введи этот код на ПК для подтверждения.", "Enter this code on your PC to allow access.") }
    static var error: String { L("Нет связи. Запроси новый QR на ПК.", "Connection failed. Request a new QR on your PC.") }
    static var lists: String { L("Списки ↓", "Save lists") }
    static var control: String { L("Управление с ПК", "Control playback from PC") }
    static var end: String { L("Отключить", "Disconnect") }
    static var free: String { L("Свободно", "Free") }
    static var save: String { L("Скачать выборку", "Download selection") }
    static var space: String { L("Недостаточно места", "Insufficient storage") }
}

@MainActor final class PCModel: ObservableObject {
    struct Offer: Decodable, Identifiable {
        let id: String
        let tracks: Int
        let sizes: [Int]
        var route: String { "/inbox/" + id }
    }
    @Published var offer: Offer?
    private var lastOffer = ""
    func inbox() async {
        guard library?.inbox == true, let client = link, !working, offer == nil,
              let data = try? await client.read("/inbox", limit: 512 << 10),
              let parcel = try? JSONDecoder().decode(Offer.self, from: data),
              parcel.id.range(of: "^[0-9a-f]{24}$", options: .regularExpression) != nil,
              parcel.id != lastOffer, (1...50000).contains(parcel.sizes.count),
              parcel.sizes.allSatisfy({ (1...(200 << 20)).contains($0) }),
              client === link else { return }
        lastOffer = parcel.id
        offer = parcel
    }
    func answer(_ transfer: Offer, accept: Bool, receive: @escaping ([URL]) -> Void) {
        guard let client = link else { return }
        offer = nil
        if !accept {
            Task { _ = try? await client.read(transfer.route + "/declined", limit: 16) }
            return
        }
        working = true
        operation = Task {
            var files = [URL]()
            do {
                let space = try Player.folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
                guard (space ?? 0) > transfer.sizes.reduce(0,+) * 2 + (8 << 20) else { throw CocoaError(.fileWriteOutOfSpace) }
                for (i,size) in transfer.sizes.enumerated() {
                    try Task.checkCancellation()
                    message = "↓ \(i+1)/\(transfer.sizes.count)"
                    files.append(try await client.blocks(bytes: size, route: transfer.route + "/" + String(i)))
                }
                guard client === link else { throw CancellationError() }
                receive(files)
                _ = try? await client.read(transfer.route + "/ok", limit: 16)
                if client === link { message = "✓" }
            } catch {
                for file in files { try? FileManager.default.removeItem(at: file) }
                _ = try? await client.read(transfer.route + "/failed", limit: 16)
                if client === link { message = (error as? CocoaError)?.code == .fileWriteOutOfSpace ? PCText.space : PCText.error }
            }
            if client === link { working = false }
        }
    }
    var scanOnOpen = false
    @Published var open = false
    @Published var invitation = ""
    @Published var restoreStatus = ""
    private var indexing: Task<Void,Never>?
    @Published var library: PCList? {
        didSet {
            indexing?.cancel()
            restoreStatus = ""
            guard let client = link, let version = library?.version, version > 0 else { return }
            indexing = Task { [weak self] in
                do {
                    try await RestoreList.sync(client, version: version) { [weak self] value in
                        guard client === self?.link, self?.library?.version == version else { return }
                        self?.restoreStatus = PCText.index + " · " + value
                    }
                } catch {
                    if !Task.isCancelled { self?.restoreStatus = PCText.index + " · —" }
                }
            }
        }
    }
    @Published var message = ""
    @Published var working = false
    @Published var refreshingCatalog = false
    @Published var control = false
    @Published var current: PCSong?
    @Published var seconds = 0.0
    @Published var duration = 0.0
    @Published var playing = false
    var link: PCTransport?
    private var audio: PCAudio?
    @Published private var output: PCStreamOutput?
    private var player: AVPlayer? { output?.player }
    var meter: WaveMeter? { output?.meter }
    var ready: Bool { output != nil }
    private weak var device: Player?
    private var operation: Task<Void, Never>?
    private var revision = 0
    private var pendingPosition: Int?
    private var generation = 0
    private var attempts = 0
    private var lastCheck = Date.distantPast
    private var pendingAudio: Task<Void,Never>?
    private var remoteVolume: Float = 1
    private var wanted = false
    private func refresh(_ client: PCTransport) async throws {
        refreshingCatalog = true
        defer { refreshingCatalog = false }
        let list = try await client.catalog()
        if client === link { library = list }
    }
    @Published var saved = PairedPC.read()
    private var discovery: NearbyPC?
    func findPC(_ id: Int) {
        disconnect()
        working = true
        discovery = NearbyPC()
        discovery?.start(id) { [weak self] url in
            guard let self else { return }
            self.working = false
            guard let url else { self.message = PCText.guide; return }
            self.invitation = url
            self.pair()
        }
    }
    func disconnect() {
        offer = nil
        discovery?.cancel()
        discovery = nil
        generation += 1
        operation?.cancel()
        if let client = link {
            if library != nil {
                Task {
                    _ = try? await client.read("/disconnect", limit: 16)
                    client.close()
                }
            } else { client.close() }
        }
        link = nil
        library = nil
        working = false
        invitation = ""
        message = ""
        stop()
    }
    func pair() {
        guard let invite = PCInvite(invitation.trimmingCharacters(in: .whitespacesAndNewlines)) else { message = PCText.error; return }
        connect(invite, resume: false)
    }
    func autoConnect(_ saved: PairedPC) {
        connect(saved.invite(false), fallback: saved)
    }
    func connect(_ invite: PCInvite?, resume: Bool = true, direct: Bool = false, fallback: PairedPC? = nil) {
        guard let invite else { message = PCText.error; return }
        disconnect()
        let client = PCTransport(invite, direct: direct ? DirectPC() : nil)
        link = client
        let code = String(Int.random(in: 100000...999999))
        message = resume ? PCText.music+"…" : "\(code)\n\(invite.fingerprint.prefix(12))\n"+PCText.confirm
        working = true
        operation = Task {
            do {
                let value = try await client.pair(resume ? nil : code)
                if !resume, client === link {
                    let binding = try await client.read("/binding", limit: 1024)
                    guard client === link else { return }
                    try PairedPC.remember(binding, from: invite)
                    saved = PairedPC.read()
                }
                guard client === link else { return }
                library = value
                message = ""
                working = false
            } catch {
                guard client === link else { return }
                disconnect()
                if let saved = fallback, saved.allowed {
                    if invite.host == URL(string: invite.origin)?.host, !saved.remote.isEmpty, saved.remote != saved.host {
                        connect(saved.invite(true), fallback: saved)
                    } else { connect(saved.invite(false), direct: true) }
                } else { message = direct ? PCText.offline : PCText.error }
            }
        }
    }
    func save(_ items: [PCSong], receive: @escaping ([URL]) -> Void) {
        guard let link, !working else { return }
        working = true
        operation = Task {
            var files = [URL]()
            do {
                if items.isEmpty { files.append(try await link.save(nil)) }
                for (n,item) in items.enumerated() {
                    try Task.checkCancellation()
                    message = "↓ \(n+1)/\(items.count)"
                    let ready = try await link.prepare(item)
                    let space = try Player.folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
                    guard (space ?? 0) > ready.bytes * 2 + (8 << 20) else { throw CocoaError(.fileWriteOutOfSpace) }
                    files.append(try await link.save(ready, chunked: item.length == 0))
                    if files.count >= 12 { receive(files); files.removeAll() }
                }
                message = "✓"
            } catch {
                if link === self.link { message = (error as? CocoaError)?.code == .fileWriteOutOfSpace ? PCText.space : PCText.error }
            }
            if !files.isEmpty { receive(files) }
            if link === self.link { working = false }
        }
    }
    func stop() {
        generation += 1
        device?.restoreCommands()
        device = nil
        pendingAudio?.cancel()
        pendingAudio = nil
        remoteVolume = 1
        attempts = 0
        player?.pause()
        output = nil
        audio = nil
        current = nil
        playing = false
        control = false
        seconds = 0
        duration = 0
        pendingPosition = nil
        revision = 0
    }
    func play(_ song: PCSong, ms: Int, on: Bool, local: Player) {
        guard let link else { return }
        if device == nil {
            local.pause()
            device = local
            local.connectCommand = { [weak self] value in
                guard let self else { return }
                if self.control || self.pendingAudio != nil {
                    if !value { self.stop() }
                } else if self.playing != value { self.toggle() }
            }
        }
        wanted = on
        if current?.id != song.id || player == nil {
            pendingPosition = ms
            if current?.id == song.id && pendingAudio != nil { return }
            pendingAudio?.cancel()
            player?.pause()
            output = nil
            audio = nil
            playing = false
            seconds = Double(ms)/1000
            current = song
            duration = 0
            message = song.length == 0 ? "AAC …" : ""
            let epoch = generation
            pendingAudio = Task {
                do {
                    let prepared = try await link.prepare(song)
                    guard !Task.isCancelled, epoch == generation else { return }
                    let source = PCAudio(prepared, link)
                    // Retain the resource loader while the asset asynchronously
                    // reads its track header. Ignore a late result after Next.
                    audio = source
                    let stream = try await PCStreamOutput(asset: source.asset())
                    guard !Task.isCancelled, epoch == generation, audio === source else { return }
                    output = stream
                    local.streamOutput = stream
                    current = prepared
                    pendingAudio = nil
                    message = ""
                    startStream(prepared, ms: pendingPosition ?? ms, on: wanted, local: local)
                } catch {
                    if !Task.isCancelled && epoch == generation { stop(); message = PCText.error }
                }
            }
            return
        }
        startStream(song, ms: ms, on: on, local: local)
    }
    private func startStream(_ song: PCSong, ms: Int, on: Bool, local: Player) {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        output?.remoteVolume = remoteVolume
        output?.configure(local.mix, volume: local.gain)
        seek(Double(ms)/1000)
        playing = on
        if on { player?.play() } else { player?.pause() }
        device?.connectInfo(song, seconds, duration, playing)
    }
    var playhead: Double {
        guard let value = player?.currentTime().seconds, value.isFinite else { return seconds }
        return max(0, min(value, duration))
    }
    func toggle() {
        guard !control, let player else { return }
        if playing { player.pause() }
        else { if seconds >= duration && duration > 0 { seek(0) }; player.play() }
        playing.toggle()
        if let current { device?.connectInfo(current, seconds, duration, playing) }
    }
    func seek(_ value: Double) {
        seconds = value
        pendingPosition = Int(value*1000)
        player?.seek(to: CMTime(seconds: value, preferredTimescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    private struct Command: Decodable {
        let rev, id, ms: Int
        let play: Bool
        let volume: Float?
        let version: Int?
    }
    func update(local: Player) async {
        if let player {
            if player.currentItem?.status == .failed { stop(); message = PCText.error; return }
            if let length = player.currentItem?.duration.seconds, length.isFinite, length > 0 {
                duration = length
                let time = player.currentTime().seconds
                if time.isFinite {
                    seconds = max(0,time)
                    pendingPosition = nil
                    if time >= length - 0.05 && player.rate == 0 { playing = false }
                    if let current { device?.connectInfo(current, seconds, duration, playing) }
                }
            }
        }
        guard let link, library != nil else { return }
        if !control {
            if let version = library?.version, Date().timeIntervalSince(lastCheck) > 9 {
                lastCheck = Date()
                do {
                    let info = try await link.read("/version", limit: 16)
                    if String(decoding: info, as: UTF8.self) != String(version) { try await refresh(link) }
                    if message == PCText.error { message = "" }
                } catch { if link === self.link { message = PCText.error } }
            }
            return
        }
        let epoch = generation
        do {
            let bytes = try await link.read("/control/\(revision)/\(pendingPosition ?? Int(seconds*1000))", limit: 1024)
            let cmd = try JSONDecoder().decode(Command.self, from: bytes)
            if let version = cmd.version, version != library?.version { try await refresh(link) }
            guard epoch == generation, control else { return }
            attempts = 0
            guard revision != cmd.rev else { return }
            if cmd.id == 0 {
                stop()
                control = true
                revision = cmd.rev
                return
            }
            remoteVolume = min(1,max(0,cmd.volume ?? 1))
            revision = cmd.rev
            if let song = library?.songs.first(where: { $0.id == cmd.id }), (0...Int(Int32.max)).contains(cmd.ms) {
                play(song, ms: cmd.ms, on: cmd.play, local: local)
            }
        } catch {
            if epoch == generation && control {
                let retry = attempts + 1
                stop()
                if retry <= 3 {
                    control = true
                    attempts = retry
                } else { message = PCText.error }
            }
        }
    }
}

struct ConnectView: View {
    @AppStorage("vinylStyle") private var vinyl = false
    @ObservedObject var model: PCModel
    @ObservedObject var room: ListeningRoom
    @Environment(\.openURL) private var browser
    let player: Player
    let index: Catalog.Index
    let receive: ([URL]) -> Void
    @State private var showQR = false
    @State private var scanning = false
    @State private var scanned: String?

    private func scan() {
        Task { @MainActor in
            if DataScannerViewController.isSupported,
               await AVCaptureDevice.requestAccess(for: .video), DataScannerViewController.isAvailable {
                scanning = true
            } else {
                showQR = true
            }
        }
    }

    private var pairing: some View {
        VStack(spacing: 12) {
            if model.saved?.allowed != true {
                Text(PCText.guide).font(WaveDesign.font(14)).foregroundStyle(WaveDesign.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
            Button(action: scan) {
                ConnectRow(title: PCText.qr, icon: "qrcode.viewfinder", primary: model.saved?.allowed != true)
            }.buttonStyle(.plain)
            DisclosureGroup(PCText.hint, isExpanded: $showQR) {
                VStack(spacing: 12) {
                    SecureField("osuwave://connect/…", text: $model.invitation)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    Button("Connect") { model.pair() }.disabled(model.invitation.isEmpty)
                }.padding(.top)
            }.font(.footnote)
        }
    }
    @State private var query = ""
    @State private var group = -1
    @State private var selected = [PCSong]()
    @State private var confirm = false
    @State private var free = 0
    @State private var size = 0
    @State private var drag: Double?
    private func local(_ song: PCSong) -> Bool { index.resolve(song.reference).file != nil }
    private func choose(_ songs: [PCSong]) {
        selected = songs.filter { !local($0) }
        guard !selected.isEmpty else { model.message = "✓"; return }
        size = selected.reduce(0) { $0 + $1.bytes }
        free = (try? Player.folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity) ?? 0
        guard size * 2 + (8 << 20) < free else { model.message = PCText.space; return }
        confirm = true
    }
    private func visible(_ list: PCList) -> [PCSong] {
        let keys = list.groups.indices.contains(group) ? Set(list.groups[group].ids) : nil
        return list.songs.filter { song in
            (keys?.contains(song.id) ?? true) && (query.isEmpty || (song.artist+" "+song.title).localizedCaseInsensitiveContains(query))
        }
    }
    @ViewBuilder private var playback: some View {
        Toggle(PCText.control, isOn: Binding(get: { model.control }, set: { value in model.stop(); model.control = value }))
        if let current = model.current {
            HStack {
                Text(current.title).font(.headline).lineLimit(1)
                Spacer()
                StreamMixerButton(player: player).disabled(model.meter == nil)
            }
            HStack {
                Button { model.toggle() } label: { Image(systemName: model.playing ? "pause.fill" : "play.fill") }
                Slider(value: Binding(get: { min(drag ?? model.seconds, max(model.duration,1)) }, set: { drag = $0 }),
                       in: 0...max(model.duration,1), onEditingChanged: { active in
                    if !active, let value = drag { model.seek(value); drag = nil }
                })
                Text("\(Int(model.seconds)) s").monospacedDigit()
            }.disabled(model.control || model.duration == 0)
        }
    }
    @ViewBuilder private func catalog(_ list: PCList) -> some View {
        let rows = visible(list)
        playback
        if !model.restoreStatus.isEmpty { Text(model.restoreStatus).font(.caption).foregroundStyle(.secondary) }
        Picker(PCText.music, selection: $group) {
            Text("♫ \(list.songs.count)").tag(-1)
            ForEach(list.groups.indices, id: \.self) { i in
                Text(i == 0 && list.groups[i].name == "♥" ? PCText.favorites : list.groups[i].name).tag(i)
            }
        }
        HStack {
            Button(PCText.lists) { model.save([], receive: receive) }
            Spacer()
            Button(PCText.save) { choose(rows) }.disabled(rows.isEmpty)
        }.disabled(model.working)
        TextField("♫", text: $query).textFieldStyle(.roundedBorder)
        List(rows) { song in
            HStack {
                SongThumbnail(file: index.resolve(song.reference).file, title: song.title, remote: song, connection: model.link)
                Button {
                    model.stop()
                    model.play(song, ms: 0, on: true, local: player)
                } label: {
                    VStack(alignment: .leading) {
                        Text(song.title).font(.headline)
                        Text(song.artist).foregroundStyle(.secondary)
                    }.lineLimit(1)
                }
                Spacer()
                if local(song) { Image(systemName: "checkmark") }
                else {
                    Button { choose([song]) } label: { Image(systemName: "arrow.down.circle").font(.title2) }
                        .disabled(model.working).accessibilityLabel(PCText.save)
                }
            }.buttonStyle(.borderless).listRowBackground(Color.clear).listRowSeparator(.hidden)
        }.listStyle(.plain).compatHiddenListBackground()
    }
    var body: some View {
        CompatNavigationStack {
            VStack(spacing: 12) {
                if !model.message.isEmpty { Text(model.message).font(.headline).textSelection(.enabled) }
                if let list = model.library { catalog(list) }
                else if model.working { ProgressView() }
                else {
                    ScrollView {
                        VStack(spacing: 12) {
                            if model.saved?.allowed == true, let saved = model.saved {
                                Button { model.autoConnect(saved) } label: {
                                    ConnectRow(title: PCText.music, icon: "desktopcomputer", primary: true)
                                }.buttonStyle(.plain)
                            }
                            pairing
                            if let member = room.profile {
                                HStack(spacing: 14) {
                                    TrackTile(title: member.username)
                                    VStack(alignment: .leading) {
                                        Text(member.username).font(.title2.bold()).lineLimit(1)
                                        Text("osu!  ·  #"+String(member.id)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }.padding(.vertical, 12)
                                if model.saved?.allowed != true {
                                    Button { model.findPC(member.id) } label: {
                                        ConnectRow(title: PCText.find, icon: "desktopcomputer")
                                    }.buttonStyle(.plain)
                                }
                                NavigationLink {
                                    RestoreView(index: index, receive: receive, cloud: true)
                                } label: { ConnectRow(title: PCText.cloud_music, icon: "icloud.and.arrow.down") }
                            }
                            if model.saved?.allowed == true && RestoreList.exists {
                                NavigationLink {
                                    RestoreView(index: index, receive: receive)
                                } label: { ConnectRow(title: PCText.restore, icon: "arrow.down.circle") }
                            }
                            if let member = room.profile {
                                NavigationLink {
                                    ProfileMusic(user: member.id, player: player)
                                } label: { ConnectRow(title: PCText.profile, icon: "music.note.list") }
                            } else {
                                Button(L("Войти через osu!", "Sign in with osu!")) { Task { await room.login(browser) } }.disabled(room.busy)
                                if !room.message.isEmpty { Text(room.message) }
                            }
                            Link(destination: ProfileMusic.site) { ConnectRow(title: PCText.discover, icon: "safari") }
                            Text(PCText.cloud_terms).font(.caption).foregroundStyle(.secondary)
                            if model.saved != nil {
                                Menu(PCText.more) {
                                    Button(PCText.forget, role: .destructive) { PairedPC.forget(); model.saved = PairedPC.read() }
                                }
                            }
                        }.padding(.vertical).frame(maxWidth: 550).frame(maxWidth: .infinity)
                    }
                }
            }.padding().background { if vinyl { VinylSurface() } else { LinearGradient(colors: [Color(red: 0.17, green: 0.115, blue: 0.21), WaveDesign.base], startPoint: .topLeading, endPoint: .bottom).ignoresSafeArea() } }.navigationTitle("osu!wave Connect").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if model.working || model.link != nil { Button(PCText.end) { model.disconnect() } }
                }
                ToolbarItem(placement: .confirmationAction) { Button { if model.library == nil { model.disconnect() }; model.open = false } label: { Image(systemName:"xmark") } }
            }
            .alert(PCText.save, isPresented: $confirm) {
                Button(PCText.save) { model.save(selected, receive: receive) }
                Button(role: .cancel) {} label: { Text(L("Отмена", "Cancel")) }
            } message: { Text("\(selected.count) · ↓ ≈ \((size+1048575)/1048576) MiB · \(PCText.free) \(free/1048576) MiB") }
        }
        .onAppear {
            model.saved = PairedPC.read()
            showQR = !model.invitation.isEmpty
            if model.scanOnOpen {
                model.scanOnOpen = false
                if model.library == nil && !model.working { scan() }
            }
        }
        .sheet(isPresented: $scanning, onDismiss: {
            if let value = scanned {
                scanned = nil
                model.invitation = value
                model.pair()
            }
        }) {
            ZStack(alignment: .topTrailing) {
                InviteCamera { value in
                    scanned = value
                    if value == nil { showQR = true }
                    scanning = false
                }.ignoresSafeArea()
                Button { scanning = false } label: {
                    Image(systemName: "xmark.circle.fill").font(.largeTitle).padding()
                }.accessibilityLabel(L("Отмена", "Cancel"))
            }
        }
        .modifier(TransferPrompt(model: model, receive: receive, active: true))
        .onChange(of: model.invitation) { if !$0.isEmpty { showQR = true } }
        .onDisappear {
            if model.library == nil { model.disconnect() }
            else if model.control { model.stop() }
        }
        .task {
            while !Task.isCancelled {
                await model.update(local: player)
                try? await Task.sleep(nanoseconds: 650_000_000)
            }
        }
    }
}

struct TransferPrompt: ViewModifier {
    @ObservedObject var model: PCModel
    let receive: ([URL]) -> Void
    let active: Bool
    func body(content: Content) -> some View {
        content.alert(item: Binding(get: { active ? model.offer : nil }, set: { model.offer = $0 })) { offer in
            Alert(title: Text(L("Принять музыку с ПК?", "Receive music from PC?")),
                  message: Text("♫ \(offer.tracks) · " + ByteCountFormatter.string(fromByteCount: Int64(offer.sizes.reduce(0,+)), countStyle: .file)),
                  primaryButton: .default(Text(PCText.save)) { model.answer(offer, accept: true, receive: receive) },
                  secondaryButton: .cancel(Text(L("Отмена", "Cancel"))) { model.answer(offer, accept: false, receive: receive) })
        }
    }
}
