import SwiftUI
import Vision
import VisionKit
import AVFoundation
import CoreText

enum WaveDesign {
    // Preserve a previously chosen style or custom wallpaper on upgrade.
    static let initialDesktop = UserDefaults.standard.object(forKey: "vinylStyle") == nil &&
        !FileManager.default.fileExists(atPath: Player.folder.appendingPathComponent("wallpaper.jpg").path)
    // Shared graphics are raw bundle files with extensions, outside Assets.car.
    static func graphic(_ name: String) -> Image {
        let png = name + ".png"
        if let source = UIImage(named: png, in: .main, compatibleWith: nil) {
            return Image(uiImage: source)
        }
        assertionFailure("Missing artwork " + png)
        return Image(systemName: "photo")
    }
    static let accent = Color(red: 1, green: 128/255, blue: 171/255)
    static let base = Color(red: 17/255, green: 17/255, blue: 20/255)
    static let muted = Color(red: 177/255, green: 172/255, blue: 187/255)
    static let copy = Color(red: 195/255, green: 190/255, blue: 203/255)
    static func font(_ size: CGFloat, _ weight: Int = 550) -> Font {
        let descriptor = UIFontDescriptor(name: "Manrope", size: size)
            .addingAttributes([UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [0x77676874: weight]])
        return Font(UIFont(descriptor: descriptor, size: size) as CTFont)
    }
}

struct WaveGlyph: View {
    let name: String
    let size: CGFloat
    init(_ name: String, _ size: CGFloat = 21) { self.name = name; self.size = size }
    var body: some View {
        WaveDesign.graphic("glyph_" + name).renderingMode(.template).resizable().frame(width: size, height: size)
    }
}

struct WaveBrand: View {
    var body: some View {
        HStack(spacing: 8) {
            WaveDesign.graphic("wave_logo").resizable().frame(width: 32, height: 32)
            Text("osu!wave").font(WaveDesign.font(24,800)).tracking(-1.1)
        }.foregroundStyle(.white).frame(height: 34)
    }
}

struct WaveSocialLinks: View {
    private func link(_ icon: String, _ label: String, _ address: String) -> some View {
        Link(destination: URL(string: address)!) {
            WaveGlyph(icon, 19).frame(width: 44, height: 44).contentShape(Rectangle())
        }.foregroundStyle(WaveDesign.copy).accessibilityLabel(Text(verbatim: label))
    }

    var body: some View {
        HStack(spacing: 0) {
            link("telegram", "Telegram · @osuwave", "https://t.me/osuwave")
            link("tiktok", "TikTok · @osuwaveuwu", "https://www.tiktok.com/@osuwaveuwu")
        }.fixedSize()
    }
}

struct VinylSurface: View {
    var name = "vinyl_paper"
    @AppStorage("introStyle") private var variant = 0
    var body: some View {
        GeometryReader { geo in
            ZStack {
                if name.hasSuffix("_paper") {
                    WaveDesign.graphic(name).resizable(resizingMode: .tile)
                } else {
                    WaveDesign.graphic(name).resizable().interpolation(.high).scaledToFill()
                        .frame(width: geo.size.width,height: geo.size.height, alignment: .top).clipped()
                }
                if name.hasPrefix("vinyl_") {
                    if variant == 1 { Color.black.opacity(0.30) }
                    if variant == 2 {
                        LinearGradient(colors: [WaveDesign.accent.opacity(0.18),Color.purple.opacity(0.07),.clear],startPoint: .topLeading,endPoint: .bottomTrailing)
                    }
                }
            }.frame(width: geo.size.width,height: geo.size.height)
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}

struct WelcomeScreen: View {
    let paired: Bool
    let account: String
    let login, files, scan, skip: () -> Void
    @State private var rules = false
    @AppStorage("vinylStyle") private var vinyl = false
    @AppStorage("introStyle") private var variant = 0
    private var square: Bool { vinyl && variant != 2 }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: square ? 9 : 15) }

    private func action(_ label: String, _ icon: String, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 10) { WaveGlyph(icon); Text(label) }
                .font(WaveDesign.font(15,790)).foregroundStyle(.white)
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 54)
                .background(.white.opacity(vinyl ? 0.031 : 0.051), in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.082)))
        }
    }

    private var scanner: some View {
        let badge = vinyl && variant != 1
        return Button(action: scan) {
            HStack(spacing: badge ? 14 : 10) {
                if badge {
                    WaveGlyph("qr",26).foregroundStyle(WaveDesign.base)
                        .frame(width: 39, height: 39).background(WaveDesign.accent, in: RoundedRectangle(cornerRadius: 7))
                } else { WaveGlyph("qr",vinyl ? 26 : 21) }
                Text(L("Сканировать QR-код", "Scan QR code")).font(WaveDesign.font(vinyl ? 16 : 15,790))
                if badge { Spacer(); WaveGlyph("right",19).foregroundStyle(WaveDesign.accent) }
            }.foregroundStyle(badge ? Color.white : vinyl ? WaveDesign.accent : WaveDesign.base)
                .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: vinyl ? 63 : 54)
                .background {
                    if badge { WaveDesign.graphic("scan_texture").resizable() }
                    else { WaveDesign.accent.opacity(vinyl ? 0.035 : 1) }
                }.clipShape(shape)
                .overlay(shape.strokeBorder(WaveDesign.accent.opacity(badge ? 0.58 : 1)))
                .shadow(color: .black.opacity(vinyl ? 0.2 : 0), radius: 7.5, y: 5)
        }
    }

    private var connect: some View {
        VStack(spacing: 0) {
            Rectangle().fill(.white.opacity(0.082)).frame(height: 1)
            Button { rules = true } label: {
                HStack(spacing: 6) {
                    Text("osu!wave Connect").font(WaveDesign.font(14,770))
                    WaveGlyph("info",16).foregroundStyle(WaveDesign.muted)
                }.padding(.top, 13).frame(minHeight: 44)
            }.foregroundStyle(.white)
            Text(paired ? L("ПК привязан через osu!wave Connect", "Paired with osu!wave Connect") :
                L("На ПК нажми Connect вверху окна,\nзатем «Подключить телефон».", "On your PC, click Connect at the top, then choose Connect phone."))
                .font(WaveDesign.font(13)).lineSpacing(2).foregroundStyle(WaveDesign.copy).frame(minHeight: 39)
            if !paired { scanner.padding(.top, 15) }
        }.alert("osu!wave Connect", isPresented: $rules) {
            Button("OK", role: .cancel) {}
        } message: { Text(PCText.guide + "\n\n" + PCText.cloud_terms + "\n\n" + PCText.hint) }
    }
    var body: some View {
        GeometryReader { geo in
            let split = geo.size.width >= 760 && geo.size.width > geo.size.height
            let width = min(geo.size.width / (split ? 2 : 1), 460)
            let scale = min(1, width/394, max(0.5,(geo.size.height - 504)/246))
            ScrollView {
                FlexStack(horizontal: split, across: 20, down: 0) {
                    VStack(spacing: 0) {
                    Button(action: skip) { WaveBrand() }.padding(.top, 8)
                    Sleeve(image: UIImage(named: vinyl ? "absolute.jpg" : "jacket0.png"), edge: (square ? 237.39 : 204.18)*scale, square: square)
                        .rotationEffect(.degrees(square ? 0 : -9))
                        .frame(height: (square ? 312 : 304)*scale)
                        .overlay {
                            if !square {
                                WaveDesign.graphic("sky_stars").resizable().frame(width: width,height: 304*scale).offset(y: -34)
                            }
                        }
                    Text(L("Твоя музыка из osu!", "Your music from osu!")).font(WaveDesign.font(square ? 29 : 30,700))
                        .tracking(-1.3).frame(minHeight: 35)
                    Text(L("Перенеси треки с компьютера\nили открой карты на телефоне.", "Bring tracks from your PC or open beatmaps on your phone."))
                        .font(WaveDesign.font(15)).lineSpacing(2).foregroundStyle(WaveDesign.copy)
                        .frame(maxWidth: 290, minHeight: 46).padding(.top, 9)
                    }.frame(maxWidth: width)
                    if !split { Spacer(minLength: 10) }
                    VStack(spacing: 11) {
                        action(account, "user", login)
                        action(L("Импортировать файлы", "Import files"), "folder", files)
                        connect.padding(.top, 12)
                    }.padding(.horizontal, 21).padding(.bottom, max(4,38-geo.safeAreaInsets.bottom))
                }.frame(width: split ? min(geo.size.width - 24, 940) : width).frame(minHeight: geo.size.height)
                    .frame(maxWidth: .infinity).multilineTextAlignment(.center)
            }.compatHiddenIndicators()
        }.background(VinylSurface(name: square ? "vinyl_hero" : "classic_hero"))
            .buttonStyle(.plain).foregroundStyle(.white)
    }
}

struct TrackDuration: View {
    let file: String
    let known: Int?
    @State private var measured: Int?
    var body: some View {
        let seconds = known ?? measured ?? 0
        Text(seconds > 0 ? String(format: "%d:%02d",seconds/60,seconds%60) : "")
            .font(WaveDesign.font(12,540)).foregroundStyle(WaveDesign.muted)
            .task(id: file) {
                measured = nil
                guard known == nil else { return }
                let asset = AVURLAsset(url: Player.folder.appendingPathComponent(file))
                guard let duration = try? await asset.load(.duration), !Task.isCancelled,
                      duration.seconds.isFinite, duration.seconds > 0, duration.seconds < 86400 else { return }
                measured = Int(duration.seconds)
            }
    }
}

struct SongThumbnail: View {
    let file: String?
    var title = ""
    var edge: CGFloat = 47
    var remote: PCSong?
    var connection: PCTransport?
    private var identity: String {
        if let file { return file }
        if let remote, let connection {
            return "pc/\(connection.invite.fingerprint)/\(remote.id)/\(remote.setId ?? 0)/\(title)"
        }
        return "missing/" + title
    }
    private static let cache = NSCache<NSString, UIImage>()
    @State private var loaded = ""
    @State private var cover: UIImage?
    var body: some View {
        Group {
            if loaded == identity, let cover { Jacket(image: cover, edge: edge) }
            else {
                WaveGlyph("playlists", 20).foregroundStyle(WaveDesign.muted)
                    .frame(width: edge, height: edge).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
            }
        }.task(id: identity) {
            let key = identity
            loaded = key
            if let cached = Self.cache.object(forKey: key as NSString) { cover = cached; return }
            cover = nil
            let image: UIImage?
            if let file {
                let url = Player.folder.appendingPathComponent(file)
                image = await Task.detached(priority: .utility) { Art.cover(for: url) }.value
            } else if let remote, let connection {
                // Ignore fast swipes. Fetch artwork only for a row that remains on screen.
                try? await Task.sleep(nanoseconds: 160_000_000)
                guard !Task.isCancelled,
                      let data = try? await connection.read("/art/" + String(remote.id), limit: 1 << 20),
                      !Task.isCancelled else { return }
                image = await Task.detached(priority: .utility) {
                    guard let thumb = Art.thumbnail(data, edge: 160) else { return nil as UIImage? }
                    return UIImage(data: thumb)
                }.value
            } else { return }
            if !Task.isCancelled, loaded == key, let image {
                Self.cache.totalCostLimit = 16 << 20
                Self.cache.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height * 4))
                cover = image
            }
        }
    }
}

// Use the existing invitation validator and confirmation screen even for a live scan.
struct InviteCamera: UIViewControllerRepresentable {
    let finish: (String?) -> Void
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var complete: ((String?) -> Void)?
        init(_ finish: @escaping (String?) -> Void) { complete = finish }
        func end(_ text: String?) {
            let handler = complete
            complete = nil
            handler?(text)
        }
        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let code) = item, let text = code.payloadStringValue, PCInvite(text) != nil {
                    scanner.stopScanning()
                    end(text)
                    return
                }
            }
        }
        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            end(nil)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let camera = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], recognizesMultipleItems: false)
        camera.delegate = context.coordinator
        Task { @MainActor in
            do { try camera.startScanning() } catch { context.coordinator.end(nil) }
        }
        return camera
    }
    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        coordinator.complete = nil
        controller.stopScanning()
    }
}


func fallbackCover(_ title: String) -> UIImage? {
    let n = title.utf16.reduce(0) { ($0 * 31 + Int($1)) % 10 }
    return UIImage(named: "jacket" + String(n) + ".png")
}
struct TrackTile: View {
    let title: String
    var body: some View {
        Jacket(image: fallbackCover(title), edge: 47).clipShape(RoundedRectangle(cornerRadius: 9))
    }
}

struct WaveGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(WaveDesign.font(12,720)).foregroundStyle(.secondary).padding(.leading, 6)
            VStack(spacing: 0) { content() }
                .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 17))
                .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.04)).allowsHitTesting(false))
        }
    }
}

struct WaveSetting: View {
    let title: String
    let icon: String
    var value = ""
    var body: some View {
        HStack(spacing: 13) {
            WaveGlyph(icon,20).foregroundStyle(WaveDesign.accent)
            Text(title).font(WaveDesign.font(14.5,685)).foregroundStyle(.white)
            Spacer(minLength: 0)
            if !value.isEmpty {
                HStack(spacing: 6) {
                    if icon == "phone" { Circle().fill(Color(red: 0.5, green: 0.89, blue: 0.7)).frame(width: 6,height: 6) }
                    Text(value).font(WaveDesign.font(12,570)).foregroundStyle(WaveDesign.muted)
                }
            }
            WaveGlyph("right",15).foregroundStyle(WaveDesign.muted)
        }.padding(.horizontal, 15).frame(minHeight: 48).contentShape(Rectangle())
    }
}

struct ConnectRow: View {
    let title: String
    let icon: String
    var primary = false
    @AppStorage("vinylStyle") private var vinyl = false
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).foregroundStyle(WaveDesign.accent)
                .frame(width: 38, height: 38).background(WaveDesign.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            Text(title).font(.custom("Manrope",size: 14).weight(.bold)).multilineTextAlignment(.leading).foregroundStyle(.white)
            Spacer()
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(WaveDesign.accent)
        }.padding(12).background(primary ? WaveDesign.accent.opacity(0.15) : Color.white.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: vinyl ? 9 : 17))
            .overlay(RoundedRectangle(cornerRadius: vinyl ? 9 : 17).stroke(primary ? WaveDesign.accent.opacity(0.48) : Color.white.opacity(0.09)))
    }
}

struct WaveSearch: View {
    @Binding var query: String
    var options: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 12) {
            WaveGlyph("search",19)
            TextField(L("Трек или исполнитель", "Song or artist"), text: $query)
                .textFieldStyle(.plain).submitLabel(.search).font(WaveDesign.font(14))
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
            }
            if let options {
                Button(action: options) { WaveGlyph("sliders",18).frame(width: 44,height: 44) }.padding(.trailing,-13)
            }
        }.foregroundStyle(WaveDesign.muted).padding(.horizontal, 13).frame(minHeight: 45)
            .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.082)).allowsHitTesting(false))
    }
}

struct ThemeSample: View {
    let name: String
    let selected: Bool
    let wallpaper: UIImage?
    let art: UIImage?
    let songs: [Song]
    @State private var artwork: UIImage?
    @State private var title = "osu!wave"
    private var cover: UIImage? {
        artwork ?? (name == "Vinyl" ? UIImage(named: "absolute.jpg") : art) ?? fallbackCover(name)
    }
    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let w = geo.size.width
                let edge = w * 0.53
                ZStack {
                    if name == "Classic", let wallpaper {
                        Image(uiImage: wallpaper).resizable().scaledToFill().frame(width: w,height: geo.size.height).clipped()
                        Color.black.opacity(0.44)
                    } else {
                        VinylSurface(name: name == "Desktop" ? "pc_mobile" : (name == "Vinyl" ? "vinyl_hero" : "classic_hero"))
                    }
                    VStack(spacing: w * 0.066) {
                        HStack {
                            WaveDesign.graphic("wave_logo").resizable().frame(width: w*0.1,height: w*0.1)
                            Text("osu!wave").font(WaveDesign.font(w*0.075,780))
                            Spacer()
                            Image(systemName: "gearshape")
                        }.font(.system(size: w*0.08))
                        Sleeve(image: cover,edge: edge,square: name == "Vinyl",previewStyle: name)
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: title).font(WaveDesign.font(w*0.078,740)).lineLimit(1)
                                Capsule().fill(WaveDesign.muted).frame(width: w*0.32,height: w*0.022)
                            }
                            Spacer()
                            Image(systemName: "heart.fill").foregroundStyle(WaveDesign.accent).font(.system(size: w*0.08))
                        }
                        WaveBars(peaks: [0.2,0.5,0.8,0.6,0.7,0.45,0.2,0.6,0.9,0.7,0.8,0.6,0.4,0.5,0.7,0.32],position: 0.4,duration: 1,spectrum: false).frame(height: w*0.12)
                        HStack(spacing: w*0.14) {
                            Image(systemName: "backward.end.fill")
                            Image(systemName: "play.circle.fill").font(.system(size: w*0.16))
                            Image(systemName: "forward.end.fill")
                        }.font(.system(size: w*0.08))
                    }.padding(.horizontal,w*0.08)
                }.frame(width:w,height:geo.size.height).clipped()
            }.aspectRatio(0.67,contentMode: .fit)
            HStack(spacing: 3) {
                if selected { Image(systemName: "checkmark") }
                Text(verbatim: name)
            }.font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(selected ? WaveDesign.accent : .white)
                .padding(.bottom,9)
        }.background(Color.white.opacity(0.05)).clipShape(RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(selected ? WaveDesign.accent : Color.white.opacity(0.14), lineWidth: selected ? 2 : 1))
            .task(id: name) {
                let preferred = name == "Desktop" ? "lsd" : name == "Vinyl" ? "vinyl" : "down"
                let defaultIndex = name == "Desktop" ? 0 : 1
                let choice = songs.first { $0.title.lowercased() == preferred && $0.file != nil }
                    ?? ((name != "Vinyl" && songs.indices.contains(defaultIndex)) ? songs[defaultIndex] : nil)
                title = choice?.title ?? (name == "Vinyl" ? "absolute" : "osu!wave")
                guard let file = choice?.file else { return }
                let url = Player.folder.appendingPathComponent(file)
                let picture = await Task.detached(priority: .utility) { Art.cover(for: url) }.value
                if !Task.isCancelled { artwork = picture }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim:name)).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
