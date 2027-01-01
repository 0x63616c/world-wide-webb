import SwiftUI

enum WallSpeaker: String, CaseIterable {
    case desk, bathroom, bedroom, kitchen
    case tv = "living_room"
    var name: String { self == .tv ? "TV" : rawValue.capitalized }
    func room(in rooms: [SoundRoom]) -> SoundRoom? {
        rooms.first { $0.id == "media_player." + rawValue }
            ?? rooms.first { $0.id == (self == .tv ? "Living Room" : name) }
    }
    static let music = allCases.filter { $0 != .tv }
    static func balance(_ rooms: [SoundRoom]) -> SonosVolumeBalance {
        SonosVolumeBalance(
            levels: Dictionary(
                uniqueKeysWithValues: music.compactMap { $0.room(in: rooms) }.map { ($0.id, $0.rawVolume) }))
    }
}

struct WallAudio: View {
    let store: any HomeDataSource
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var paper: Color { Color(uiColor: .systemBackground) }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            VStack(spacing: 14) {
                player.padding(14).wallTile(h * 0.152)
                VStack(spacing: 0) {
                    ForEach(WallSpeaker.music, id: \.self) { row($0) }
                }.padding(.horizontal, 14).padding(.vertical, 5).wallTile()
                row(.tv).padding(.horizontal, 14).wallTile(h * 0.13)
                car.padding(14).wallTile(h * 0.22)
            }
        }
    }

    private var player: some View {
        let desk = WallSpeaker.desk.room(in: store.rooms)
        let playing = desk?.playing == true
        let levels = WallSpeaker.balance(store.rooms).levels
        return HStack(spacing: 14) {
            VStack(spacing: 5) {
                HStack {
                    Text("Sonos").font(.system(size: 24))
                    Spacer()
                    Text(
                        desk == nil
                            ? "Unavailable"
                            : playing ? "\(SonosVolumeBalance.average(Array(levels.values)))%" : "Paused"
                    )
                    .foregroundStyle(.secondary)
                }
                TimelineView(.animation(minimumInterval: 1 / 24, paused: reduce || !playing)) { time in
                    Canvas { context, size in
                        let phase = time.date.timeIntervalSinceReferenceDate * 5
                        for i in 0..<52 {
                            let x = Double(i)
                            let envelope = abs(sin(x * 5.1) * cos(x * 1.39))
                            let wave = playing ? 0.25 + 0.75 * abs(sin(phase + x * 0.34)) : 0.08
                            let height = 3 + (size.height - 3) * envelope * wave
                            let rect = CGRect(
                                x: x * size.width / 52, y: (size.height - height) / 2, width: 2.6, height: height)
                            context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .foreground)
                        }
                    }
                }
            }
            Button {
                if let desk { store.send(.transport(desk.id, playing ? .pause : .play)) }
            } label: {
                Circle().overlay(
                    Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 24)).foregroundStyle(
                        paper))
            }.frame(width: 72).disabled(desk == nil || store.pending.contains("sound"))
                .accessibilityLabel(playing ? "Pause Sonos" : "Play Sonos")
        }
    }
    private func row(_ speaker: WallSpeaker) -> some View {
        let room = speaker.room(in: store.rooms)
        let muted = room?.muted == true
        return HStack(spacing: 12) {
            WallLevel(
                label: speaker.name, value: room?.rawVolume, muted: room?.muted == true,
                leadingIcon: speaker == .tv ? "tv" : nil
            ) { level in
                if let room { store.send(.rawVolume(room.id, level)) }
            }.id(room?.id)
            Button {
                if let room { store.send(.mute(room.id)) }
            } label: {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundStyle(muted ? paper : Color.primary)
                    .frame(width: 51, height: 51)
                    .background(Color.primary.opacity(muted ? 1 : 0.13), in: .rect(cornerRadius: 17))
            }.disabled(room == nil).accessibilityLabel((muted ? "Unmute " : "Mute ") + speaker.name)
        }.opacity(room == nil ? 0.5 : 1)
    }
    @ViewBuilder private var car: some View {
        if store.status(for: .tesla) == .live {
            let data = store.tesla.data
            HStack(spacing: 16) {
                Circle().stroke(.primary.opacity(0.13), lineWidth: 9)
                    .overlay(
                        Circle().trim(from: 0, to: Double(data.pct) / 100).stroke(
                            style: StrokeStyle(lineWidth: 9, lineCap: .round)
                        ).rotationEffect(.degrees(-90))
                    )
                    .overlay(Text("\(data.pct)%").font(.system(size: 32)).padding(10))
                    .frame(maxWidth: 114).padding(4.5)
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tesla").font(.system(size: 21))
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(data.range)").font(.system(size: 46)).tracking(-2)
                        Text("mi")
                    }
                    HStack(spacing: 5) {
                        if data.charging && store.tesla.availability != .offline { Image(systemName: "bolt.fill") }
                        Text(store.tesla.availability == .offline ? "Last known" : data.chargeLabel).foregroundStyle(
                            .secondary)
                    }.font(.system(size: 18))
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Text("Tesla unavailable")
        }
    }
}
