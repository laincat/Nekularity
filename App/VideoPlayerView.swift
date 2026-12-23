import AetherEngine
import AVFoundation
import AVKit
import Combine
import NekularityKit
import Observation
import SwiftUI

/// Plays one episode with AetherEngine.
///
/// The engine is created once per screen and kept for as long as the sheet is
/// open: it owns a decode pipeline, so making a new one per redraw would tear
/// the picture down. The provider's headers go into `LoadOptions` because many
/// origins check `Referer` or `User-Agent` on every segment, not just the
/// playlist.
@MainActor
@Observable
final class VideoPlayerModel {
    private(set) var engine: AetherEngine?
    private(set) var failure: String?
    private(set) var phase = "idle"
    private(set) var duration: Double?
    /// The engine's own clock, read when the screen closes.
    private(set) var position: Double = 0
    private(set) var format = ""
    /// Which pipeline is serving, and what the engine offers for the native
    /// subtitle route. Read by the diagnostic element below, which exists only
    /// when a run asks for it: on the native route AVKit draws the captions, so an
    /// overlay that shows nothing is not evidence that no subtitle was selected.
    private(set) var route = ""
    private(set) var nativeSubtitleCount = 0
    private(set) var nativeDefaultOrdinal: Int?
    /// The position the client asked this session to start from. A later clock
    /// reading cannot prove the resume decision (a player that restarted at zero
    /// can also show 13 seconds once it has been open a while), so the test reads
    /// the request itself.
    private(set) var startPosition: Double = 0
    /// Caption lines AVPlayer actually presents on `.remoteBypass`. That route
    /// hands the legible selection to AVPlayer and clears `subtitleCues`.
    ///
    /// AVPlayer composites the caption into its own layer, so the picture shows
    /// it - including in PiP, AirPlay and an external display, which only ever
    /// get the layer. The host does not draw a second copy; it keeps the text
    /// here so the caption is also an accessibility element.
    private(set) var nativeCues: [String] = []
    @ObservationIgnored private var cueItem: AVPlayerItem?
    @ObservationIgnored private var cueOutput: AVPlayerItemLegibleOutput?
    @ObservationIgnored private var cueSink: CueSink?
    /// Playback speed the user picked; the engine clamps it to what this route can do.
    private(set) var rate: Float = 1
    /// What the source offers. Empty is a fact worth showing, not an error.
    private(set) var subtitleTracks: [TrackInfo] = []
    private(set) var activeSubtitleID: Int?
    /// The picture's own clock, ~10 Hz. `state` does not change while playing, so
    /// anything drawn against time has to read this rather than `position`.
    private(set) var time: Double = 0
    private(set) var cues: [SubtitleCue] = []
    /// Picture in Picture for the native and software playback routes.
    @ObservationIgnored let pip = PiPController()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var watch: AnyCancellable?
    @ObservationIgnored private var clockWatch: AnyCancellable?
    @ObservationIgnored private var positionWatch: AnyCancellable?

    private(set) var hasPlaybackPosition = false

    private func observePosition(_ value: Double) {
        guard value.isFinite, value > 0, hasPlaybackPosition || value > startPosition else { return }
        hasPlaybackPosition = true
        position = value
    }

    func start(_ play: VideoPlay, from startPosition: Double) async {
        guard !started else { return }
        started = true
        self.startPosition = startPosition
        guard let url = play.url.flatMap(URL.init(string:)) else {
            failure = "这个源没有给出可直接播放的地址"
            return
        }
        // PiP and background audio both need the audio session to be a playback
        // one; setting it here rather than at launch keeps a text-only reader from
        // taking over the speaker.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        do {
            VideoPlayerView.installDiagnosticLog()
            let made = try AetherEngine()
            engine = made
            try await made.load(url: url, startPosition: startPosition,
                                options: LoadOptions(
                                    httpHeaders: play.requestHeaders,
                                    nativeSubtitlePreferredLanguages: Self.subtitleLanguages,
                                    preferredSubtitleLanguages: Self.subtitleLanguages))
            try Task.checkCancellation()
            position = startPosition
            made.play()
            watchCues(made)
            watch = made.objectWillChange.sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.sync(made) }
            }
            // Separate object on purpose: subscribing to the engine's own publisher
            // would re-render the whole screen ten times a second.
            clockWatch = made.clock.$sourceTime.sink { [weak self] value in
                Task { @MainActor [weak self] in self?.time = value }
            }
            // `position` was only updated when the engine published a state change,
            // so closing a player mid-episode reported wherever the last change was.
            positionWatch = made.clock.$currentTime.sink { [weak self] value in
                Task { @MainActor [weak self] in self?.observePosition(value) }
            }
            sync(made)
        } catch {
            failure = error.localizedDescription
        }
    }

    /// The languages a new episode starts with: the person's own choice from
    /// this screen when there is one, else the system's order. `SubtitlePreference`
    /// owns the rules (Chinese keeps its script) and is unit-tested in Kit.
    static var subtitleLanguages: [String] {
        SubtitlePreference(stored: UserDefaults.standard.string(forKey: Self.subtitlePreferenceKey) ?? "")
            .languages()
    }

    /// Stored as a device-wide `UserDefaults` preference, like the reader's layout.
    static var subtitlePreferenceKey: String { VideoPlayerView.subtitlePreferenceKey }

    /// AVPlayer's legible output is the one source of cue text on the bypass.
    /// It must be attached before a track is chosen: a cue only reaches the
    /// delegate when it is presented, which a paused or ended item never does.
    /// `suppressesPlayerRendering` stays false, so AVPlayer keeps compositing
    /// the caption into its layer. That is what puts the words on screen, and it
    /// is also what carries them into PiP, AirPlay and an external display:
    /// those surfaces only ever receive the layer, never the host's view tree.
    /// The host therefore does not draw a second copy - it only keeps the text
    /// for accessibility. The delegate still receives the strings.
    private func watchCues(_ engine: AetherEngine) {
        guard let item = engine.currentAVPlayer?.currentItem, item !== cueItem else { return }
        cueItem = item
        let output = AVPlayerItemLegibleOutput()
        output.suppressesPlayerRendering = false
        output.advanceIntervalForDelegateInvocation = 0
        let sink = CueSink { [weak self, weak item] lines in
            Task { @MainActor [weak self, weak item] in
                guard let self, let item, self.cueItem === item,
                      self.engine?.activeSubtitleTrackIndex != nil else { return }
                self.nativeCues = lines
            }
        }
        output.setDelegate(sink, queue: .main)
        item.add(output)
        cueOutput = output
        cueSink = sink
        nativeCues = []
    }

    private func sync(_ engine: AetherEngine) {
        let seconds = engine.duration
        if seconds.isFinite, seconds > 0 { duration = seconds }
        observePosition(engine.currentTime)
        format = String(describing: engine.videoFormat)
        route = String(describing: engine.videoRoute)
        nativeSubtitleCount = engine.nativeSubtitleTracks.count
        nativeDefaultOrdinal = engine.nativeSubtitleDefaultOrdinal
        subtitleTracks = engine.subtitleTracks
        activeSubtitleID = engine.activeSubtitleTrackIndex
        cues = engine.subtitleCues
        watchCues(engine)
        // Native playback supplies an AVPlayer; software playback supplies its display layer.
        pip.update(player: engine.currentAVPlayer, software: engine.softwarePiPSource)
        // Same player, same layer, but the position moved: the window's scrubber
        // reads these snapshots.
        pip.refresh()
        switch engine.state {
        case .idle: phase = "idle"
        case .loading: phase = "loading"
        case .playing: phase = "playing"
        case .paused: phase = "paused"
        case .seeking: phase = "seeking"
        case .ended: phase = "ended"
        case .error(let message): phase = "error"; failure = message
        }
    }

    /// Speed, capped by what the engine says this route can do: 2× video, 3× audio.
    func setRate(_ value: Float) {
        rate = value
        engine?.setRate(value)
    }

    var maxRate: Float { engine?.maxSupportedRate ?? 2 }

    /// nil clears the subtitle, which is a choice and not a failure.
    ///
    /// The choice becomes the default for the next episode: someone who reads
    /// English subtitles should not re-pick them on every title, and turning
    /// them off once should stick too.
    func selectSubtitle(_ id: Int?) {
        guard let engine else { return }
        if let id {
            engine.selectSubtitleTrack(index: id)
            activeSubtitleID = id
            if let tag = subtitleTracks.first(where: { $0.id == id })?.language,
               let normalised = SubtitlePreference.normalise(tag) {
                remember(.language(normalised))
            }
        } else {
            engine.clearSubtitle()
            // Deselecting a legible track can end delivery without a final empty cue.
            nativeCues = []
            activeSubtitleID = nil
            remember(.off)
        }
    }

    private func remember(_ preference: SubtitlePreference) {
        UserDefaults.standard.set(preference.stored, forKey: VideoPlayerView.subtitlePreferenceKey)
    }

    func stop() {
        watch = nil
        clockWatch = nil
        positionWatch = nil
        if let item = cueItem, let output = cueOutput { item.remove(output) }
        cueItem = nil
        cueOutput = nil
        cueSink = nil
        nativeCues = []
        engine?.stop()
        engine = nil
    }
}

/// The player screen: the engine's surface, a title bar and a transport.
///
/// A video that plays only in full screen and cannot be paused is an unfinished
/// screen, so the pause control is here rather than left to a system overlay.
struct VideoPlayerView: View {
    /// Where the device-wide remembered subtitle choice lives in `UserDefaults`.
    static let subtitlePreferenceKey = "videoSubtitlePreference"

    let title: String
    let play: VideoPlay
    /// The provider and show this belongs to. Empty means "no show identity", and
    /// then no opening is offered rather than one guessed from the episode title.
    ///
    /// Declared before `startPosition` on purpose: a memberwise initialiser takes
    /// its arguments in declaration order, and every call site reads
    /// provider → show → position.
    var provider: String = ""
    var showTitle: String = ""
    /// Where to start, for a file the library already knows.
    var startPosition: Double = 0
    struct NextEpisode {
        let title: String
        let select: @MainActor () -> Void
    }
    var nextEpisode: NextEpisode? = nil
    @AppStorage("tide.videoRate") private var preferredRate = 1.0
    /// Called when the screen closes, with where playback got to.
    var onClose: ((Double, Double) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(IntroStore.self) private var intros
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.tidePresentation) private var presentation
    @State private var model = VideoPlayerModel()
    @State private var retryStart: Double?
    @State private var attempt = 0
    @State private var danmaku: [DanmakuComment] = []
    @State private var showsDanmaku = true
    @State private var scrubTime: Double?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var importingDanmaku = false
    @State private var danmakuNote: String?

    var body: some View {
        NavigationStack {
            Group {
                if let failure = model.failure {
                    ContentUnavailableView {
                        Label("无法播放", systemImage: "exclamationmark.triangle")
                            .accessibilityIdentifier("video.failure")
                    } description: { Text(failure) } actions: {
                        Button("重试") {
                            saveProgress()
                            if model.hasPlaybackPosition { retryStart = model.position }
                            model.stop()
                            model = VideoPlayerModel()
                            attempt += 1
                        }
                    }
                } else if let engine = model.engine {
                    VStack(spacing: 0) {
                        AetherPlayerSurface(engine: engine)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .overlay { danmakuLayer }
                            .overlay { nativeCaptionLayer }
                            .overlay(alignment: .bottom) { subtitleLayer }
                        bottomBar(engine)
                    }
                } else {
                    ProgressView("正在打开…")
                }
            }
            .navigationTitle(title)
            .tideImmersive()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.pip.isPossible {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            model.pip.toggle()
                        } label: {
                            Image(systemName: model.pip.isActive
                                  ? "pip.exit" : "pip.enter")
                        }
                        .accessibilityLabel(model.pip.isActive ? "退出画中画" : "进入画中画")
                        .accessibilityIdentifier("video.pip")
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                        .accessibilityIdentifier("video.close")
                }
            }
            .task(id: attempt) {
                await model.start(play, from: retryStart ?? startPosition)
                if !Task.isCancelled, preferredRate != 1 { model.setRate(Float(preferredRate)) }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { saveProgress() }
            }
            .alert(danmakuNote ?? "", isPresented: Binding(get: { danmakuNote != nil },
                                                          set: { if !$0 { danmakuNote = nil } })) {
                Button("好") { danmakuNote = nil }
            }
            .fileImporter(isPresented: $importingDanmaku,
                          allowedContentTypes: [.xml, .json, .plainText]) { result in
                loadDanmaku(result)
            }
            .tint(Color(red: 0.38, green: 0.88, blue: 0.82))
            .background(Color.black.ignoresSafeArea())
            .environment(\.colorScheme, .dark)
            .tidePlayerPresentation(presentation)
            .onDisappear {
                // Button dismissal and the sheet's swipe gesture share one exit.
                // Capture progress before stopping the engine resets its clock.
                saveProgress()
                model.stop()
            }
        }
    }

    private func saveProgress() {
        guard model.hasPlaybackPosition, let duration = model.duration else { return }
        onClose?(model.position, duration)
    }

    private var playbackClock: Double { scrubTime ?? model.time }

    private func primaryTransport(_ engine: AetherEngine, duration: Double) -> some View {
        let canSeek = duration.isFinite && duration > 0
        return HStack(spacing: 10) {
            Button {
                guard canSeek,
                      let target = PlaybackProgress.seekTarget(current: model.time, delta: -15, duration: duration) else { return }
                Task { await engine.seek(to: target) }
            } label: {
                Image(systemName: "gobackward.15").font(.title2).frame(width: 48, height: 48)
            }
            .disabled(!canSeek)
            .accessibilityLabel("后退 15 秒").accessibilityIdentifier("video.back15")
            Button {
                engine.togglePlayPause()
            } label: {
                Image(systemName: model.phase == "playing" ? "pause.fill" : "play.fill")
                    .font(.title2).frame(width: 48, height: 48)
                    .background(.tint.opacity(0.18), in: Circle())
            }
            .accessibilityLabel(model.phase == "playing" ? "暂停" : "播放")
            .accessibilityIdentifier("video.playPause")
            .accessibilityValue(model.phase)
            Button {
                guard canSeek,
                      let target = PlaybackProgress.seekTarget(current: model.time, delta: 15, duration: duration) else { return }
                Task { await engine.seek(to: target) }
            } label: {
                Image(systemName: "goforward.15").font(.title2).frame(width: 48, height: 48)
            }
            .disabled(!canSeek)
            .accessibilityLabel("快进 15 秒").accessibilityIdentifier("video.forward15")
            if let nextEpisode {
                Spacer(minLength: 4)
                Button {
                    nextEpisode.select()
                    dismiss()
                } label: {
                    Label(nextEpisode.title, systemImage: "forward.end.fill")
                        .labelStyle(.titleAndIcon).lineLimit(2).font(.caption.bold())
                        .frame(minHeight: 44).padding(.horizontal, 10)
                        .background(.tint.opacity(0.12), in: Capsule())
                }
                .accessibilityLabel("下一集 · " + nextEpisode.title)
                .accessibilityIdentifier("video.nextEpisode")
            } else {
                Spacer(minLength: 0)
            }
        }
    }

    private func secondaryTransport(_ engine: AetherEngine) -> some View {
        HStack(spacing: 8) {
            speedMenu(engine)
            subtitleMenu(engine)
            danmakuMenu
            Spacer(minLength: 4)
            if !model.format.isEmpty {
                Text(model.format.uppercased()).font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
            if Self.diagnosticRequested {
                // Keep attribution available to tests without exposing an extra visual row.
                Text(Self.diagnosticLabel(model))
                    .font(.caption2).foregroundStyle(.clear)
                    .accessibilityIdentifier("video.diagnostic")
            }
        }
    }

    /// One continuous card: scrub and timestamps first, primary transport below,
    /// then options that change how the same playback is presented or continued.
    @ViewBuilder
    private func bottomBar(_ engine: AetherEngine) -> some View {
        VStack(spacing: 8) {
            if let duration = model.duration, duration > 0 {
                VStack(spacing: 2) {
                    HStack {
                        Text(PlaybackProgress.clock(playbackClock)).accessibilityIdentifier("video.elapsed")
                        Spacer()
                        Text(PlaybackProgress.clock(duration))
                            .accessibilityIdentifier("video.duration")
                            .accessibilityValue(PlaybackProgress.clock(model.time))
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Slider(value: Binding(get: { min(duration, max(0, playbackClock)) },
                                          set: { scrubTime = $0 }), in: 0...duration, onEditingChanged: { editing in
                        if !editing, let target = scrubTime {
                            scrubTime = nil
                            Task { await engine.seek(to: target) }
                        }
                    })
                    .tint(Tide.teal)
                    .accessibilityLabel("播放进度")
                    .accessibilityValue(PlaybackProgress.clock(playbackClock))
                    .accessibilityAdjustableAction { direction in
                        let step: Double = direction == .increment ? 10 : -10
                        let target = min(duration, max(0, model.time + step))
                        Task { await engine.seek(to: target) }
                    }
                    .accessibilityIdentifier("video.seek")
                }
            }
            primaryTransport(engine, duration: max(0, model.duration ?? 0))
            ViewThatFits(in: .horizontal) {
                secondaryTransport(engine).fixedSize(horizontal: true, vertical: false)
                ScrollView(.horizontal, showsIndicators: false) { secondaryTransport(engine) }
            }
            if let mark = introMark, mark.contains(model.position) {
                Button {
                    Task { await engine.seek(to: mark.end) }
                } label: {
                    Label("跳过片头", systemImage: "forward.fill").font(.callout)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("video.skipIntro")
            }
        }
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8)
        .frame(maxWidth: 580)
        .background {
            if reduceTransparency { RoundedRectangle(cornerRadius: 24).fill(Color(white: 0.08)) }
        }
        .glassEffect(reduceTransparency ? .identity : .regular, in: .rect(cornerRadius: 24))
        .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 4)
    }

    private var danmakuMenu: some View {
        Menu {
            Toggle("显示弹幕", isOn: $showsDanmaku)
            Button("加载弹幕文件…") { importingDanmaku = true }
            if !danmaku.isEmpty {
                Button("清除弹幕", role: .destructive) { danmaku = [] }
            }
            Divider()
            if !provider.isEmpty, !showTitle.isEmpty {
                Button("把当前位置标为片头起点") {
                    intros.mark(provider: provider, title: showTitle,
                                start: model.position, end: model.position + 90)
                }
                if introMark != nil {
                    Button("清除片头标记", role: .destructive) {
                        intros.forget(provider: provider, title: showTitle)
                    }
                }
            }
        } label: {
            Image(systemName: danmaku.isEmpty ? "text.bubble" : "text.bubble.fill")
        }
        .accessibilityLabel("弹幕与片头")
        .accessibilityIdentifier("video.danmaku")
        .accessibilityValue(danmaku.isEmpty ? "无弹幕" : "\(danmaku.count) 条")
    }

    private var introMark: IntroMark? {
        guard !provider.isEmpty, !showTitle.isEmpty else { return nil }
        return intros.mark(provider: provider, title: showTitle)
    }

    /// Only the recent window is drawn, and only when the toggle is on. Drawing
    /// thousands of lines over a video is how playback stutters.
    @ViewBuilder
    private var danmakuLayer: some View {
        if showsDanmaku, !danmaku.isEmpty {
            let active = DanmakuParser.active(danmaku, at: model.time)
            VStack {
                // Position, not the comment's own id: the same words can be sent
                // twice at the same second, and duplicate ids make SwiftUI drop
                // one of them.
                ForEach(Array(active.filter { $0.placement == .top }.enumerated()), id: \.offset) { _, comment in
                    danmakuLine(comment)
                }
                Spacer()
                ForEach(Array(active.filter { $0.placement != .top }.suffix(6).enumerated()), id: \.offset) { _, comment in
                    danmakuLine(comment)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 40)
            .allowsHitTesting(false)
        }
    }

    /// Text cues from the engine, drawn as an overlay.
    ///
    /// Bitmap cues (PGS/DVB) are deliberately not drawn here: they arrive as images
    /// with their own geometry, and the software route already composites them into
    /// the frames it renders. Drawing an image cue badly would be worse than leaving
    /// it to the path that already does it.
    @ViewBuilder
    private var subtitleLayer: some View {
        let lines = engineCueLines
        if !lines.isEmpty {
            VStack(spacing: 2) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.black.opacity(reduceTransparency ? 1 : 0.8), in: RoundedRectangle(cornerRadius: 4))
                }
            }
            .padding(.horizontal, 16)
            .allowsHitTesting(false)
        }
    }

    /// The caption text on the route where AVPlayer draws it.
    ///
    /// It carries no pixels: AVPlayer composites the caption into its own
    /// layer, and drawing it here as well would show the same words twice.
    /// It is here so the caption is still an accessibility element - a picture
    /// of a caption is not something a screen reader can read.
    @ViewBuilder
    private var nativeCaptionLayer: some View {
        let lines = model.nativeCues
        if !lines.isEmpty {
            VStack {
                Spacer()
                VStack(spacing: 2) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.callout)
                            .opacity(0)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .contain)
        }
    }

    /// What the host draws: the engine's own cues on the paths where it decodes
    /// them. On `.remoteBypass` the engine clears `subtitleCues` and hands the
    /// legible selection to AVPlayer, which draws the caption itself.
    private var engineCueLines: [String] {
        model.cues
            .filter { $0.startTime <= model.time && model.time < $0.endTime }
            .compactMap(\.text)
            .filter { !$0.isEmpty }
    }

    private func danmakuLine(_ comment: DanmakuComment) -> some View {
        Text(comment.text)
            .font(.callout.weight(.medium))
            .foregroundStyle(Color(hex: comment.color))
            .shadow(color: .black.opacity(0.8), radius: 2)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Reads a file the user picked. Both formats are accepted because both are
    /// what downloaders produce, and asking which one it is would be a question
    /// with no good answer.
    private func loadDanmaku(_ result: Result<URL, any Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let text = try String(contentsOf: url, encoding: .utf8)
            let parsed = url.pathExtension.lowercased() == "json"
                ? DanmakuParser.parse(json: text)
                : DanmakuParser.parse(xml: text)
            if parsed.isEmpty {
                danmakuNote = "这个文件里没有读到弹幕"
            } else {
                danmaku = parsed
                danmakuNote = "已加载 \(parsed.count) 条"
            }
        } catch {
            danmakuNote = error.localizedDescription
        }
    }

    /// Speeds the engine can actually hold. 2× is its cap for video, so offering
    /// 3× here would be offering a number that does nothing.
    private func speedMenu(_ engine: AetherEngine) -> some View {
        Menu {
            ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { rate in
                Button {
                    preferredRate = Double(rate)
                    model.setRate(rate)
                } label: {
                    if rate == model.rate {
                        Label(Self.speedLabel(rate), systemImage: "checkmark")
                    } else {
                        Text(Self.speedLabel(rate))
                    }
                }
            }
        } label: {
            Text(Self.speedLabel(model.rate)).font(.caption.monospacedDigit())
        }
        .accessibilityLabel("播放速度")
        .accessibilityIdentifier("video.speed")
        .accessibilityValue(Self.speedLabel(model.rate))
    }

    /// A menu rather than a cycle button: a source with six subtitle tracks is
    /// common, and cycling to the sixth is not a control.
    @ViewBuilder
    private func subtitleMenu(_ engine: AetherEngine) -> some View {
        if !model.subtitleTracks.isEmpty {
            Menu {
                Button {
                    model.selectSubtitle(nil)
                } label: {
                    if model.activeSubtitleID == nil {
                        Label("关闭字幕", systemImage: "checkmark")
                    } else {
                        Text("关闭字幕")
                    }
                }
                Divider()
                // The way back: a remembered language is a default, and a
                // default nobody can undo is a setting, not a choice.
                Button {
                    UserDefaults.standard.removeObject(forKey: VideoPlayerView.subtitlePreferenceKey)
                    if let track = SubtitlePreference.pick(
                        model.subtitleTracks, languages: SubtitlePreference.system.languages(),
                        language: { $0.language }) {
                        model.selectSubtitle(track.id)
                    } else {
                        model.selectSubtitle(nil)
                    }
                } label: {
                    if UserDefaults.standard.string(forKey: VideoPlayerView.subtitlePreferenceKey) == nil {
                        Label("跟随系统语言", systemImage: "checkmark")
                    } else {
                        Text("跟随系统语言")
                    }
                }
                ForEach(model.subtitleTracks, id: \.id) { track in
                    Button {
                        model.selectSubtitle(track.id)
                    } label: {
                        if track.id == model.activeSubtitleID {
                            Label(Self.trackLabel(track), systemImage: "checkmark")
                        } else {
                            Text(Self.trackLabel(track))
                        }
                    }
                }
            } label: {
                Image(systemName: model.activeSubtitleID == nil
                      ? "captions.bubble" : "captions.bubble.fill")
            }
            .accessibilityLabel("字幕")
            .accessibilityIdentifier("video.subtitles")
        }
    }

    /// Set by the interface tests (`NK_VIDEO_DIAGNOSTIC=1`); absent for everyone
    /// else, so the label never becomes part of the product.
    static var diagnosticRequested: Bool {
        ProcessInfo.processInfo.environment["NK_VIDEO_DIAGNOSTIC"] == "1"
    }

    /// Under the same switch, the engine's own lines go to
    /// `Documents/engine.log` in the app's container, where CI collects them. The
    /// subtitle route decides who draws captions, and only the engine log says
    /// which option AVFoundation actually selected.
    static func installDiagnosticLog() {
        guard diagnosticRequested, EngineLog.handler == nil,
              let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else { return }
        let url = folder.appendingPathComponent("engine.log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        guard let file = try? FileHandle(forWritingTo: url) else { return }
        let lock = NSLock()
        EngineLog.handler = { line in
            lock.lock()
            defer { lock.unlock() }
            file.write(Data((line + "\n").utf8))
        }
    }

    private static func diagnosticLabel(_ model: VideoPlayerModel) -> String {
        "route=\(model.route) cues=\(model.cues.count) tracks=\(model.subtitleTracks.count)"
            + " active=\(model.activeSubtitleID.map(String.init) ?? "none")"
            + " native=\(model.nativeSubtitleCount) default=\(model.nativeDefaultOrdinal.map(String.init) ?? "none")"
            + " start=\(String(format: "%.1f", model.startPosition))"
    }

    private static func speedLabel(_ rate: Float) -> String {
        rate == rate.rounded() ? "\(Int(rate))×" : String(format: "%g×", rate)
    }

    /// The language if the container has one, else the track's own name, else its
    /// number: a menu of six rows all reading "字幕" is not a menu.
    private static func trackLabel(_ track: TrackInfo) -> String {
        if let language = track.language, !language.isEmpty {
            return Locale.current.localizedString(forIdentifier: language) ?? language
        }
        if !track.name.isEmpty { return track.name }
        return "字幕 \(track.id)"
    }


}

/// On devices that support Picture in Picture, use the native player layer or
/// the software decoder's sample-buffer layer as the window's content source.
@MainActor
@Observable
final class PiPController: NSObject, AVPictureInPictureControllerDelegate {
    private(set) var isPossible = false
    private(set) var isActive = false
    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var attached: AVPlayer?
    @ObservationIgnored private var software: SoftwarePiPSource?
    /// The PiP window asks these synchronously, from whatever thread AVKit is on.
    /// A stored property of this class is out of reach there, and `assumeIsolated`
    /// would trap if the assumption were ever wrong, so the two answers live in a
    /// box that can be read from any thread. The main actor writes it on every
    /// engine publish; the window reads whatever was last written.
    nonisolated let transport = TransportSnapshot()

    /// Would tear down a running window if it were recreated per publish.
    @ObservationIgnored private var nativeLayer: AVPlayerLayer?

    /// The native route hands out an `AVPlayer`; the software route decodes into its
    /// own layer. Both can show a window, through two different content sources.
    func update(player: AVPlayer?, software: SoftwarePiPSource?) {
        if let player {
            updateNative(player)
            return
        }
        guard let software else { return }
        // Rebuilding around the same layer would tear down a window that is open.
        guard software !== self.software else { return }
        self.software = software
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            isPossible = false
            return
        }
        let made = AVPictureInPictureController(
            contentSource: .init(sampleBufferDisplayLayer: software.layer, playbackDelegate: self))
        made.delegate = self
        controller = made
        isPossible = true
        refresh()
    }

    /// Re-reads the transport answers. Called on every engine publish, so the
    /// window's scrubber follows playback.
    func refresh() {
        guard let software else { return }
        transport.store(range: software.timeRange(), paused: software.isPaused)
    }

    private func updateNative(_ player: AVPlayer) {
        // The engine re-emits the player on every reload; rebuilding the
        // controller each time would drop an open window.
        guard player !== attached else { return }
        attached = player
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            isPossible = false
            return
        }
        // The content source takes a layer, not a player: a player has to be given
        // to a layer before it has anything to show in the window.
        let layer = AVPlayerLayer(player: player)
        nativeLayer = layer
        let made = AVPictureInPictureController(contentSource: .init(playerLayer: layer))
        made.delegate = self
        controller = made
        isPossible = true
    }

    func toggle() {
        guard let controller else { return }
        if controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        } else {
            controller.startPictureInPicture()
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in self.isActive = true }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        Task { @MainActor in self.isActive = false }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: any Error) {
        Task { @MainActor in self.isActive = false }
    }
}

/// The two answers AVKit asks synchronously from its own thread.
///
/// A lock rather than an actor because the question is synchronous: waiting for a
/// main-actor hop to answer `pictureInPictureControllerTimeRangeForPlayback` is not
/// possible, and answering with a value read without one would be a data race on a
/// 48-byte struct.
final class TransportSnapshot: @unchecked Sendable {
    private let lock = NSLock()
    private var range = CMTimeRange(start: .zero, duration: .indefinite)
    private var paused = true

    var current: (range: CMTimeRange, paused: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (range, paused)
    }

    func store(range: CMTimeRange, paused: Bool) {
        lock.lock()
        defer { lock.unlock() }
        self.range = range
        self.paused = paused
    }
}

/// The four transport answers a sample-buffer PiP window asks for.
///
/// The engine keeps the frame timeline, so these are forwarded rather than
/// computed here: answering from this screen's own clock would drift from what the
/// window is showing.
extension PiPController: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                setPlaying playing: Bool) {
        Task { @MainActor in self.software?.setPlaying(playing) }
    }

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(
        _ controller: AVPictureInPictureController) -> CMTimeRange {
        // Read on the calling thread: the source answers from the engine, and
        // hopping would answer a stale range to a synchronous question.
        transport.current.range
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(
        _ controller: AVPictureInPictureController) -> Bool {
        transport.current.paused
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
        // Nothing to lay out: the layer is the engine's and it sizes itself.
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                skipByInterval skipInterval: CMTime,
                                                completion completionHandler: @escaping () -> Void) {
        let seconds = skipInterval.seconds
        Task { @MainActor in
            self.software?.skip(by: seconds.isFinite ? seconds : 0)
        }
        // Answered here rather than inside the hop: carrying the completion handler
        // across an isolation boundary is what the compiler objected to, and the
        // window does not need it to mean "the skip landed" — it asks for the new
        // time range next, which is refreshed from the engine.
        completionHandler()
    }
}

/// Turns the attributed strings AVPlayer presents into plain lines for the
/// overlay. An empty batch withdraws the previous line, which is how turning
/// subtitles off removes the caption.
final class CueSink: NSObject, AVPlayerItemLegibleOutputPushDelegate, @unchecked Sendable {
    private let receive: ([String]) -> Void
    init(_ receive: @escaping ([String]) -> Void) { self.receive = receive }

    func legibleOutput(_ output: AVPlayerItemLegibleOutput,
                       didOutputAttributedStrings strings: [NSAttributedString],
                       nativeSampleBuffers: [Any],
                       forItemTime itemTime: CMTime) {
        var lines: [String] = []
        var seen = Set<String>()
        for string in strings {
            let text = string.string.trimmingCharacters(in: .whitespacesAndNewlines)
            // One cue can arrive as several attributed strings (style runs),
            // which used to draw the same line twice.
            if !text.isEmpty, seen.insert(text).inserted { lines.append(text) }
        }
        receive(lines)
    }
}
