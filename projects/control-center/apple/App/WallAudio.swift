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
    let openMixer: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var paper: Color { Color(uiColor: .systemBackground) }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            VStack(spacing: 14) {
                player.padding(14).wallTile(h * 0.152)
                VStack(spacing: 0) {
                    ForEach(WallSpeaker.music, id: \.self) { WallChannel(store: store, speaker: $0) }
                }.padding(.horizontal, 14).padding(.vertical, 5).wallTile()
                WallChannel(store: store, speaker: .tv).padding(.horizontal, 14).wallTile(h * 0.13)
                car.padding(14).wallTile(h * 0.22)
            }
        }
    }

    private var player: some View {
        let desk = WallSpeaker.desk.room(in: store.rooms)
        let playing = desk?.playing == true
        let levels = WallSpeaker.balance(store.rooms).levels
        return HStack(spacing: 14) {
            Button(action: openMixer) {
                VStack(spacing: 5) {
                    HStack {
                        Text("Sonos").font(.system(size: 24))
                        Image(systemName: "chevron.right").font(.system(size: 14)).foregroundStyle(.secondary)
                        Spacer()
                        if desk?.usesMacMedia == true {
                            Text("Mac Play/Pause").foregroundStyle(.secondary)
                        } else {
                            Text(
                                desk == nil
                                    ? "Unavailable"
                                    : playing ? "\(SonosVolumeBalance.average(Array(levels.values)))%" : "Paused"
                            ).foregroundStyle(.secondary)
                        }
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
            }.accessibilityLabel("Open Sonos mixer")
            Button {
                if let desk { store.send(.transport(desk.id, playing ? .pause : .play)) }
            } label: {
                Circle().overlay(
                    Image(systemName: desk?.playPauseSymbol ?? "play.fill").font(.system(size: 24)).foregroundStyle(
                        paper))
            }.frame(width: 72).disabled(desk == nil || store.pending.contains("sound"))
                .accessibilityLabel(
                    desk?.usesMacMedia == true ? "Mac Play/Pause" : playing ? "Pause Sonos" : "Play Sonos")
        }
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
                    .overlay {
                        if data.charging && store.tesla.availability != .offline && !reduce && data.pct > 8 {
                            TimelineView(.animation(minimumInterval: 1 / 20)) { time in
                                let progress =
                                    time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4) / 4
                                let position = (Double(data.pct) / 100 - 0.05) * progress
                                Circle().trim(from: position, to: position + 0.05).stroke(
                                    .secondary, style: StrokeStyle(lineWidth: 9, lineCap: .round)
                                ).opacity(0.45 * sin(progress * .pi)).rotationEffect(.degrees(-90))
                            }
                        }
                    }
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
                        if data.charging && store.tesla.availability != .offline {
                            Image(systemName: "bolt.fill").foregroundStyle(.green)
                        }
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

struct WallChannel: View {
    let store: any HomeDataSource
    let speaker: WallSpeaker
    var expanded = false
    private var paper: Color { Color(uiColor: .systemBackground) }
    var body: some View {
        let room = speaker.room(in: store.rooms)
        let muted = room?.muted == true
        return HStack(spacing: 12) {
            WallLevel(
                label: speaker.name, value: room?.rawVolume, muted: room?.muted == true,
                leadingIcon: speaker == .tv ? "tv" : nil, showMeter: !expanded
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
}

struct WallMixer: View {
    let store: any HomeDataSource
    let close: () -> Void
    private var desk: SoundRoom? { WallSpeaker.desk.room(in: store.rooms) }
    private var playing: Bool { desk?.playing == true }
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(WallSpeaker.music, id: \.self) {
                WallChannel(store: store, speaker: $0, expanded: true)
            }
        }
    }
    var body: some View {
        let mix = WallSpeaker.balance(store.rooms)
        GeometryReader { geo in
            let wide = geo.size.width > 620 && geo.size.width > geo.size.height
            VStack(spacing: 14) {
                HStack {
                    Text("Sonos").font(.system(size: 29, weight: .semibold))
                    Image(systemName: "waveform").symbolEffect(
                        .variableColor.iterative, options: .repeating, isActive: playing && !reduce)
                    Spacer()
                    Button(action: close) {
                        Image(systemName: "xmark").frame(width: 46, height: 46).background(
                            .primary.opacity(0.12), in: Circle())
                    }.accessibilityLabel("Close mixer")
                }
                let layout = wide ? AnyLayout(HStackLayout(spacing: 32)) : AnyLayout(VStackLayout(spacing: 12))
                layout {
                    record.frame(
                        maxWidth: wide ? .infinity : 320, maxHeight: wide ? .infinity : max(96, geo.size.height * 0.34))
                    rows.frame(minHeight: 224)
                }
                WallLevel(
                    label: "Master",
                    value: mix.levels.isEmpty ? nil : SonosVolumeBalance.average(Array(mix.levels.values)),
                    showMeter: false
                ) {
                    store.send(.roomVolumes(mix.adjusted(to: $0)))
                }.padding(.horizontal, 17).frame(height: 72).background(
                    .primary.opacity(0.08), in: .rect(cornerRadius: 20))
            }.padding(wide ? 28 : 16)
                .font(.system(size: wide ? 24 : 19, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                .background(.primary.opacity(0.08)).background(Color(uiColor: .systemBackground))
                .clipShape(.rect(cornerRadius: 30))
        }.frame(maxWidth: 1180, maxHeight: 820)
    }

    private var record: some View {
        ZStack {
            Circle().fill(
                AngularGradient(
                    colors: [
                        .black, .gray.opacity(0.65), .black, .black, .gray.opacity(0.34), .black, .gray.opacity(0.58),
                        .black, .black, .black,
                    ], center: .center)
            ).background(.black, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.19), lineWidth: 2))
                .shadow(color: .black.opacity(0.38), radius: 9, y: 8)
            Canvas { context, size in
                let d = size.width
                for i in 1...58 {
                    let r = d * CGFloat(i) * 0.005
                    let circle = Path(ellipseIn: CGRect(origin: .zero, size: size).insetBy(dx: r, dy: r))
                    context.stroke(circle, with: .color(.white.opacity(i % 11 == 0 ? 0.2 : 0.075)), lineWidth: 0.8)
                }
            }
            TimelineView(.animation(minimumInterval: 1 / 24, paused: reduce || !playing)) { time in
                Canvas { context, size in
                    let r = size.width / 2
                    context.translateBy(x: r, y: r)
                    let text = Array("LOS ANGELES  •  SIDE A  •  AFTER HOURS  •  SONOS  •  STEREO  •  ")
                    let turn = Angle.degrees(360 / Double(text.count))
                    for char in text {
                        context.draw(
                            Text(String(char)).font(.system(size: r * 0.05, weight: .semibold)).foregroundColor(.white),
                            at: CGPoint(x: 0, y: -r * 0.436))
                        context.rotate(by: turn)
                    }
                }.rotationEffect(
                    .degrees(
                        playing && !reduce
                            ? time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 7.2) * 50 : 0))
            }
            GeometryReader { geo in
                Button {
                    if let desk { store.send(.transport(desk.id, playing ? .pause : .play)) }
                } label: {
                    Circle().fill(.white).overlay(
                        Image(systemName: desk?.playPauseSymbol ?? "play.fill").font(
                            .system(size: geo.size.width * 0.105)
                        ).foregroundStyle(.black))
                }.frame(width: max(44, geo.size.width * 0.33)).position(x: geo.size.width / 2, y: geo.size.height / 2)
                    .disabled(desk == nil || store.pending.contains("sound"))
                    .accessibilityLabel(
                        desk?.usesMacMedia == true ? "Mac Play/Pause" : playing ? "Pause Sonos" : "Play Sonos")
            }
        }.aspectRatio(1, contentMode: .fit)
    }
}
