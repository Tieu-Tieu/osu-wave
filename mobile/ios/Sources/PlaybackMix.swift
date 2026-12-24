import AVFoundation
import SwiftUI

enum WaveMod: String, CaseIterable {
    case half = "HT", day = "DC", normal = "1×", double = "DT", night = "NC"
    var rate: Double {
        switch self {
        case .half, .day: return 0.75
        case .double, .night: return 1.5
        case .normal: return 1
        }
    }
    var preserve: Bool { self != .day && self != .night }
    var label: String {
        switch self {
        case .half: return "Half Time"
        case .double: return "Double Time"
        case .day: return "Daycore"
        case .night: return "Nightcore"
        case .normal: return "1×"
        }
    }
}

struct PlaybackMix: Codable {
    static let bands: [Float] = [60,150,400,1000,2500,6000,12000]
    static let curves: [[Int]] = [
        [0,0,0,0,0,0,0], [5,4,1,0,0,0,0], [-2,-1,1,3,3,1,0],
        [-1,-1,0,0,1,3,4], [3,2,0,-2,0,2,3]
    ]
    var preset = 0
    var custom = PlaybackMix.curves[0]
    var levels: [Int] { preset == 5 ? custom : Self.curves[preset] }
    mutating func set(_ i: Int, _ db: Int) {
        if preset != 5 { custom = levels; preset = 5 }
        custom[i] = max(-9,min(9,db))
    }
    static func restore() -> PlaybackMix {
        guard let data = UserDefaults.standard.data(forKey: "playbackEQ"),
              let saved = try? JSONDecoder().decode(Self.self, from: data),
              (0...5).contains(saved.preset), saved.custom.count == bands.count,
              saved.custom.allSatisfy({ (-9...9).contains($0) }) else { return PlaybackMix() }
        return saved
    }
    func configure(_ eq: AVAudioUnitEQ, sampleRate: Double = 44100) {
        let db = levels
        eq.globalGain = -Float(max(0,db.max() ?? 0))
        for (i, band) in eq.bands.enumerated() {
            band.filterType = .parametric
            guard Double(Self.bands[i]) < sampleRate/2 else { band.bypass = true; continue }
            band.frequency = Self.bands[i]
            band.bandwidth = 1.2
            band.gain = Float(db[i])
            band.bypass = db[i] == 0
        }
        eq.bypass = preset == 0
    }
}

// Keep a single audio tap for the lifetime of the streamed item. AVPlayer
// still reads arbitrary ranges via PCAudio, including after a seek.
final class PCStreamOutput {
    let player: AVPlayer
    let meter: WaveMeter?
    var remoteVolume: Float = 1

    @MainActor init(asset: AVAsset) async throws {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        try Task.checkCancellation()
        guard let track = tracks.first else { throw Catalog.Problem.invalid }
        let item = AVPlayerItem(asset: asset)
        let tap = WaveMeter()
        item.audioMix = tap.mix(for: track)
        meter = item.audioMix == nil ? nil : tap
        player = AVPlayer(playerItem: item)
    }

    func configure(_ mix: PlaybackMix, volume: Float) {
        player.volume = min(1, max(0, volume * remoteVolume))
        meter?.configure(bands: PlaybackMix.bands.map { NSNumber(value: $0) },
                         gains: mix.levels.map { NSNumber(value: $0) })
    }
}

struct StreamMixerButton: View {
    @ObservedObject var player: Player
    var visibility: ((Bool) -> Void)? = nil
    @State private var open = false
    var body: some View {
        Button { open = true } label: {
            WaveGlyph("sliders", 20).frame(width: 44, height: 44)
                .foregroundStyle(player.mix.preset == 0 ? WaveDesign.copy : WaveDesign.accent)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Микшер", "Mixer"))
        .accessibilityIdentifier("pc.mixer")
        .onChange(of: open) { visibility?($0) }
        .onDisappear { if open { visibility?(false) } }
        .sheet(isPresented: $open) {
            VStack(spacing: 18) {
                HStack {
                    Text(L("Микшер", "Mixer")).font(.title2.bold())
                    Spacer()
                    Button("OK") { open = false }
                }
                WaveMixPanel(player: player, mods: false)
            }
            .padding().compatDetents(largeOnly: true).tint(WaveDesign.accent)
            .preferredColorScheme(.dark)
        }
    }
}

struct WaveMixPanel: View {
    @ObservedObject var player: Player
    let mods: Bool
    private let columns = [GridItem(.flexible()),GridItem(.flexible())]
    private var titles: [String] {
        [L("Ровный звук","Flat"), L("Больше баса","Bass boost"), L("Вокал","Vocals"),
         L("Яркие высокие","Bright"), L("Электроника","Electronic"), L("Мой пресет","Custom")]
    }
    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(WaveDesign.font(14,700)).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(selected ? WaveDesign.accent : Color.white)
                .background(selected ? WaveDesign.accent.opacity(0.18) : Color.white.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 11))
        }.buttonStyle(.plain)
    }
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if mods {
                    HStack {
                        Text(L("Скорость","Speed"))
                        Spacer()
                        Text(String(format: "%.2f×",player.speed)).monospacedDigit().foregroundStyle(WaveDesign.accent)
                    }
                    Slider(value: Binding(get: { player.speed },set: { player.setRate($0, preserve: player.preserve) }),
                           in: 0.5...2, step: 0.01)
                    Toggle(L("Сохранять тон","Keep pitch"),isOn: Binding(get: { player.preserve },
                           set: { player.setRate(player.speed, preserve: $0) }))
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach([WaveMod.half,.double,.day,.night],id: \.self) { mod in
                            chip(mod.label,selected: player.mod == mod) { player.apply(mod) }
                        }
                    }
                    chip("1×",selected: player.mod == .normal) { player.apply(.normal) }
                } else {
                    HStack {
                        Image(systemName: "speaker.wave.2")
                        Slider(value: $player.gain, in: 0...1)
                        Text("\(Int(player.gain*100))%").monospacedDigit().foregroundStyle(WaveDesign.accent)
                    }
                    Divider()
                    Text(L("Эквалайзер","Equalizer")).font(WaveDesign.font(18,700)).frame(maxWidth: .infinity,alignment: .leading)
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(0..<6,id: \.self) { i in
                            chip(titles[i],selected: player.mix.preset == i) { player.mix.preset = i }
                        }
                    }
                    ForEach(PlaybackMix.bands.indices,id: \.self) { i in
                        let hz = PlaybackMix.bands[i]
                        HStack {
                            Text(hz < 1000 ? "\(Int(hz)) Hz" : String(format: "%.1f kHz",hz/1000))
                                .frame(width: 65,alignment: .leading)
                            Slider(value: Binding(get: { Double(player.mix.levels[i]) },
                                   set: { player.mix.set(i,Int($0.rounded())) }),in: -9...9,step: 1)
                            Text(String(format: "%+d dB",player.mix.levels[i])).monospacedDigit()
                                .foregroundStyle(WaveDesign.accent).frame(width: 50,alignment: .trailing)
                        }.font(.footnote)
                    }
                }
            }.padding(.horizontal,4)
        }.preferredColorScheme(.dark)
    }
}
