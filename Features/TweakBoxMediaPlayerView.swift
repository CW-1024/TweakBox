// TweakBox 音视频播放器：AVPlayer 播放同目录音视频列表，
// 支持倍速、循环、后台播放与锁屏/控制中心远程控制；
// 文件 Tab 点按音视频进入，长按菜单保留 QuickLook 预览。
import SwiftUI
import AVFoundation
import MediaPlayer
import AVKit

// MARK: - 媒体模型

/// 播放选择：同目录全部音视频（按名称排序）加起始下标。
struct TweakBoxMediaSelection: Identifiable {
    let id = UUID()
    let urls: [URL]
    let startIndex: Int
}

enum TweakBoxLoopMode: String, CaseIterable {
    case off, all, one

    var next: TweakBoxLoopMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }
    var title: String {
        switch self {
        case .off: return "循环关闭"
        case .all: return "列表循环"
        case .one: return "单曲循环"
        }
    }
    var icon: String { self == .one ? "repeat.1" : "repeat" }
}

/// 播放控制器：AVPlayer 加远程命令与锁屏信息，页面关闭时停止并清理。
final class TweakBoxMediaPlayerController: ObservableObject {
    static let rates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    let player = AVPlayer()
    @Published private(set) var urls: [URL] = []
    @Published private(set) var index = 0
    @Published private(set) var isPlaying = false
    /// 缓冲中（已请求播放但数据未跟上），与暂停区分。
    @Published private(set) var isBuffering = false
    @Published private(set) var isVideo = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var artwork: UIImage?
    @Published var rate: Float = 1
    @Published var loopMode: TweakBoxLoopMode = .off
    @Published var errorMessage: String?
    /// 外挂字幕（同名 .srt）与当前字幕行、音频波形峰值。
    @Published private(set) var subtitleCues: [(start: Double, end: Double, text: String)] = []
    @Published var subtitlesOn = true
    @Published private(set) var waveform: [Float] = []
    var currentSubtitle: String? {
        guard subtitlesOn else { return nil }
        return subtitleCues.first { currentTime >= $0.start && currentTime < $0.end }?.text
    }
    /// 画中画控制器，视频层就绪后创建。
    private var pipController: AVPictureInPictureController?
    @Published private(set) var pipPossible = false

    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var remoteTargets: [(MPRemoteCommand, Any)] = []
    private var started = false
    private var lastNowPlayingSecond = -1
    /// 用户意图播放状态：缓冲时 timeControlStatus 不是 playing，
    /// 不能据此误判为已暂停。
    private var wantsPlayback = false
    /// 当前曲目已加载失败：再点播放重新加载，不对失败 item 空转。
    private var failed = false
    /// 中断开始前的播放意图，中断结束只恢复原本在播的。
    private var wasPlayingBeforeInterruption = false

    init() {
        let defaults = UserDefaults.standard
        let savedRate = defaults.float(forKey: "TweakBoxPlaybackRate")
        if savedRate > 0 { rate = savedRate }
        if let saved = defaults.string(forKey: "TweakBoxLoopMode"),
           let mode = TweakBoxLoopMode(rawValue: saved) {
            loopMode = mode
        }
    }

    deinit { stop() }

    func start(selection: TweakBoxMediaSelection) {
        guard !started else { return }
        started = true
        urls = selection.urls
        configureAudioSession()
        registerRemoteCommands()
        observeInterruptions()
        load(index: min(max(selection.startIndex, 0), max(urls.count - 1, 0)), autoplay: true)
    }

    /// 页面关闭：暂停、清锁屏信息、注销远程命令、释放音频会话。
    func stop() {
        guard started else { return }
        started = false
        wantsPlayback = false
        wasPlayingBeforeInterruption = false
        player.pause()
        isPlaying = false
        isBuffering = false
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        statusObservation?.invalidate()
        statusObservation = nil
        for observer in [endObserver, failObserver, interruptionObserver, routeObserver] {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
        endObserver = nil; failObserver = nil
        interruptionObserver = nil; routeObserver = nil
        for (command, token) in remoteTargets { command.removeTarget(token) }
        remoteTargets.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        try? AVAudioSession.sharedInstance().setActive(
            false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - 播放控制

    func togglePlay() { wantsPlayback ? pause() : play() }

    func play() {
        if failed {
            load(index: index, autoplay: true)
            return
        }
        guard player.currentItem != nil else { return }
        // 播完停在结尾时再点播放，从头开始。
        if duration > 0, currentTime >= duration - 0.3 {
            seek(to: 0)
        }
        wantsPlayback = true
        player.playImmediately(atRate: rate)
        isPlaying = true
        isBuffering = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        updateNowPlaying(force: true)
    }

    func pause() {
        wantsPlayback = false
        player.pause()
        isPlaying = false
        isBuffering = false
        updateNowPlaying(force: true)
    }

    func seek(to seconds: Double) {
        let target = min(max(seconds, 0), duration > 0 ? duration : seconds)
        currentTime = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { self?.updateNowPlaying(force: true) }
        }
    }

    func skip(by seconds: Double) { seek(to: currentTime + seconds) }

    func setRate(_ newRate: Float) {
        rate = newRate
        UserDefaults.standard.set(newRate, forKey: "TweakBoxPlaybackRate")
        if wantsPlayback { player.rate = newRate }
        updateNowPlaying(force: true)
    }

    func cycleLoopMode() {
        loopMode = loopMode.next
        UserDefaults.standard.set(loopMode.rawValue, forKey: "TweakBoxLoopMode")
    }

    func next(manual: Bool = true) {
        guard !urls.isEmpty else { return }
        if index + 1 < urls.count {
            load(index: index + 1, autoplay: wantsPlayback)
        } else if manual || loopMode == .all {
            load(index: 0, autoplay: wantsPlayback)
        } else {
            pause()
            seek(to: duration)
        }
    }

    func previous() {
        guard !urls.isEmpty else { return }
        // 播放超过 3 秒先回本首开头，再按才切上一首（与系统播放器一致）。
        if currentTime > 3 {
            seek(to: 0)
        } else {
            load(index: index > 0 ? index - 1 : urls.count - 1,
                 autoplay: wantsPlayback)
        }
    }

    func select(index newIndex: Int) {
        guard urls.indices.contains(newIndex), newIndex != index else {
            if newIndex == index { togglePlay() }
            return
        }
        load(index: newIndex, autoplay: wantsPlayback)
    }

    // MARK: - 加载曲目

    private func load(index newIndex: Int, autoplay: Bool) {
        guard urls.indices.contains(newIndex) else { return }
        index = newIndex
        let url = urls[newIndex]
        currentTime = 0
        duration = 0
        title = url.deletingPathExtension().lastPathComponent
        artist = ""
        artwork = nil
        isVideo = TweakBoxMediaKind.isVideo(url)
        errorMessage = nil
        failed = false
        lastNowPlayingSecond = -1

        subtitleCues = Self.loadSubtitles(for: url)
        waveform = []
        if !isVideo { loadWaveform(for: url, expectedIndex: newIndex) }
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        observe(item: item)
        loadMetadata(for: url, expectedIndex: newIndex)
        if autoplay {
            play()
        } else {
            wantsPlayback = false
            isPlaying = false
            isBuffering = false
            updateNowPlaying(force: true)
        }
    }

    private func observe(item: AVPlayerItem) {
        statusObservation?.invalidate()
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self, self.player.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    let seconds = CMTimeGetSeconds(item.duration)
                    if seconds.isFinite, seconds > 0 { self.duration = seconds }
                    self.updateNowPlaying(force: true)
                case .failed:
                    self.playbackFailed(item.error)
                    self.updateNowPlaying(force: true)
                default:
                    break
                }
            }
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            if self.loopMode == .one {
                self.seek(to: 0)
                self.play()
            } else {
                self.next(manual: false)
            }
        }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
        ) { [weak self] note in
            guard let self else { return }
            self.playbackFailed(
                note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)
        }
        if timeObserver == nil {
            timeObserver = player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
            ) { [weak self] time in
                guard let self else { return }
                let seconds = CMTimeGetSeconds(time)
                if seconds.isFinite { self.currentTime = seconds }
                if let itemDuration = self.player.currentItem?.duration {
                    let total = CMTimeGetSeconds(itemDuration)
                    if total.isFinite, total > 0 { self.duration = total }
                }
                // 缓冲（waiting）仍是播放意图中，不误判为暂停；
                // 只有用户暂停/播完/失败才清播放状态。
                self.isBuffering = self.wantsPlayback
                    && self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                self.isPlaying = self.wantsPlayback
                    && self.player.timeControlStatus != .paused
                self.updateNowPlaying()
            }
        }
    }

    /// 同名 .srt 外挂字幕解析（UTF-8/GB18030 兜底读）。
    private static func loadSubtitles(for url: URL) -> [(start: Double, end: Double, text: String)] {
        let srt = url.deletingPathExtension().appendingPathExtension("srt")
        guard let data = try? Data(contentsOf: srt) else { return [] }
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))) ?? ""
        func seconds(_ stamp: String) -> Double {
            let parts = stamp.replacingOccurrences(of: ",", with: ".")
                .split(separator: ":").compactMap { Double($0) }
            guard parts.count == 3 else { return 0 }
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        }
        var cues: [(Double, Double, String)] = []
        for block in text.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n").map(String.init)
            guard let timing = lines.first(where: { $0.contains("-->") }) else { continue }
            let bounds = timing.components(separatedBy: "-->")
            guard bounds.count == 2 else { continue }
            let body = lines.drop(while: { !$0.contains("-->") }).dropFirst()
                .joined(separator: "\n")
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            if !body.isEmpty {
                cues.append((seconds(bounds[0].trimmingCharacters(in: .whitespaces)),
                             seconds(bounds[1].trimmingCharacters(in: .whitespaces)), body))
            }
        }
        return cues
    }

    /// 音频波形：解码采样取 120 段峰值，点按波形可跳转。
    private func loadWaveform(for url: URL, expectedIndex: Int) {
        Task.detached(priority: .utility) { [weak self] in
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
                  let reader = try? AVAssetReader(asset: asset) else { return }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVNumberOfChannelsKey: 1,
            ])
            reader.add(output)
            guard reader.startReading() else { return }
            var samples: [Int16] = []
            while let buffer = output.copyNextSampleBuffer(),
                  let block = CMSampleBufferGetDataBuffer(buffer) {
                var length = 0
                var pointer: UnsafeMutablePointer<Int8>?
                CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil,
                                            totalLengthOut: &length, dataPointerOut: &pointer)
                if let pointer, length > 0 {
                    pointer.withMemoryRebound(to: Int16.self, capacity: length / 2) {
                        samples.append(contentsOf: UnsafeBufferPointer(start: $0, count: length / 2))
                    }
                }
                if samples.count > 40_000_000 { break }
            }
            let bars = 120
            var peaks: [Float] = []
            if !samples.isEmpty {
                let per = max(samples.count / bars, 1)
                for bar in 0..<bars {
                    let slice = samples[(bar * per)..<min((bar + 1) * per, samples.count)]
                    peaks.append(Float(slice.map { abs(Int($0)) }.max() ?? 0) / 32768)
                }
            }
            await MainActor.run {
                guard let self, self.index == expectedIndex, self.started else { return }
                self.waveform = peaks
            }
        }
    }

    /// 视频层就绪后建画中画控制器。
    func attachPictureInPicture(layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              pipController == nil else { return }
        pipController = AVPictureInPictureController(playerLayer: layer)
        pipController?.canStartPictureInPictureAutomaticallyFromInline = true
        pipPossible = pipController != nil
    }
    func togglePictureInPicture() {
        guard let pipController else { return }
        if pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        } else {
            pipController.startPictureInPicture()
        }
    }

    private func playbackFailed(_ error: Error?) {
        failed = true
        wantsPlayback = false
        isPlaying = false
        isBuffering = false
        errorMessage = "播放失败：%@".tweakBoxFormat(
            error?.localizedDescription ?? "未知错误".tweakBoxLocalized)
    }

    /// 异步读标题/艺人/封面与是否有视频轨，回来时确认还是当前曲目。
    private func loadMetadata(for url: URL, expectedIndex: Int) {
        Task { [weak self] in
            let asset = AVURLAsset(url: url)
            let videoTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
            let metadata = (try? await asset.load(.commonMetadata)) ?? []
            var metaTitle: String?
            var metaArtist: String?
            var metaArtwork: UIImage?
            for entry in metadata {
                switch entry.commonKey {
                case .commonKeyTitle:
                    metaTitle = try? await entry.load(.stringValue)
                case .commonKeyArtist:
                    metaArtist = try? await entry.load(.stringValue)
                case .commonKeyArtwork:
                    if let data = try? await entry.load(.dataValue) {
                        metaArtwork = UIImage(data: data)
                    }
                default:
                    break
                }
            }
            await MainActor.run {
                guard let self, self.index == expectedIndex, self.started else { return }
                self.isVideo = !videoTracks.isEmpty
                if let metaTitle, !metaTitle.isEmpty { self.title = metaTitle }
                if let metaArtist { self.artist = metaArtist }
                if let metaArtwork { self.artwork = metaArtwork }
                self.updateNowPlaying(force: true)
            }
        }
    }

    // MARK: - 音频会话、远程命令、锁屏信息

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
    }

    private func observeInterruptions() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self,
                  let typeValue = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeValue)
            else { return }
            switch type {
            case .began:
                // 记下中断前是否在播（含缓冲），原本暂停的不自动恢复。
                self.wasPlayingBeforeInterruption = self.wantsPlayback
                self.pause()
            case .ended:
                let optionsValue = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let shouldResume = AVAudioSession.InterruptionOptions(
                    rawValue: optionsValue).contains(.shouldResume)
                if shouldResume, self.wasPlayingBeforeInterruption {
                    self.play()
                }
                self.wasPlayingBeforeInterruption = false
            @unknown default:
                break
            }
        }
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let reasonValue = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: reasonValue) == .oldDeviceUnavailable
            else { return }
            // 耳机拔出暂停后不因随后中断结束被自动恢复。
            self?.wasPlayingBeforeInterruption = false
            self?.pause()
        }
    }

    private func registerRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        func add(_ command: MPRemoteCommand,
                  handler: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
            command.isEnabled = true
            remoteTargets.append((command, command.addTarget(handler: handler)))
        }
        add(center.playCommand) { [weak self] _ in self?.play(); return .success }
        add(center.pauseCommand) { [weak self] _ in self?.pause(); return .success }
        add(center.togglePlayPauseCommand) { [weak self] _ in self?.togglePlay(); return .success }
        add(center.nextTrackCommand) { [weak self] _ in self?.next(); return .success }
        add(center.previousTrackCommand) { [weak self] _ in self?.previous(); return .success }
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.preferredIntervals = [10]
        add(center.skipForwardCommand) { [weak self] _ in self?.skip(by: 10); return .success }
        add(center.skipBackwardCommand) { [weak self] _ in self?.skip(by: -10); return .success }
        add(center.changePlaybackPositionCommand) { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(to: event.positionTime)
            return .success
        }
        center.changePlaybackRateCommand.supportedPlaybackRates =
            Self.rates.map { NSNumber(value: $0) }
        add(center.changePlaybackRateCommand) { [weak self] event in
            guard let event = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            self?.setRate(event.playbackRate)
            return .success
        }
    }

    private func updateNowPlaying(force: Bool = false) {
        guard started else { return }
        let second = Int(currentTime)
        guard force || second != lastNowPlayingSecond else { return }
        lastNowPlayingSecond = second
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(rate),
            MPNowPlayingInfoPropertyMediaType: isVideo
                ? MPNowPlayingInfoMediaType.video.rawValue
                : MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if !artist.isEmpty { info[MPMediaItemPropertyArtist] = artist }
        if let artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(
                boundsSize: artwork.size) { _ in artwork }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }
}

/// 音视频扩展名判定（AVFoundation 可播格式）。
enum TweakBoxMediaKind {
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]
    static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "flac", "aiff", "aif", "caf"]
    static func isVideo(_ url: URL) -> Bool {
        videoExtensions.contains(url.pathExtension.lowercased())
    }
    static func isAudio(_ url: URL) -> Bool {
        audioExtensions.contains(url.pathExtension.lowercased())
    }
    static func isMedia(_ url: URL) -> Bool { isVideo(url) || isAudio(url) }
}

// MARK: - 播放页面

struct TweakBoxMediaPlayerView: View {
    @TweakBoxLanguageWatch private var languageWatch
    let selection: TweakBoxMediaSelection
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @StateObject private var controller = TweakBoxMediaPlayerController()
    @State private var scrubValue: Double?
    @State private var showRateMenu = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    stage
                    waveformBar
                    titleBlock
                    progressBlock
                    controls
                    mediaTools
                    if controller.urls.count > 1 { playlist }
                }
                .padding(TweakBoxTheme.pageInset)
                .frame(maxWidth: TweakBoxTheme.contentMaxWidth)
                .frame(maxWidth: .infinity)
            }
            .background(TweakBoxGlassBackground())
            .tweakBoxGlassNavigationBar(title: controller.title, localized: false)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成".tweakBoxLocalized) { dismiss() }.tweakBoxGlassBarTextButton(prominent: true)
                }
            }
        }
        .onChange(of: controller.index) { _ in scrubValue = nil }
        .onAppear { controller.start(selection: selection) }
        .onDisappear { controller.stop() }
        .tweakBoxMessageDialog(title: "提示", message: Binding(
            get: { controller.errorMessage },
            set: { controller.errorMessage = $0 }))
        .tweakBoxGlassMenu(isPresented: $showRateMenu, aboveTabBar: false,
                           items: TweakBoxMediaPlayerController.rates.map { value in
            TweakBoxGlassMenuItem(Self.rateText(value), icon: "gauge.with.dots.needle.33percent",
                                  selected: controller.rate == value) {
                controller.setRate(value)
            }
        })
    }

    /// 视频画面或音频封面（无封面时占位图）。
    @ViewBuilder
    private var stage: some View {
        Group {
            if controller.isVideo {
                TweakBoxVideoLayerView(player: controller.player, controller: controller)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .background(Color.black)
            } else if let artwork = controller.artwork {
                Image(uiImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: 300, maxHeight: 300)
                    .aspectRatio(1, contentMode: .fit)
            } else {
                ZStack {
                    // 音频占位与页面同色系：暖米到灰绿渐变，主色图标。
                    LinearGradient(
                        colors: scheme == .dark
                            ? [Color(red: 0.45, green: 0.40, blue: 0.32).opacity(0.55),
                               Color(red: 0.35, green: 0.42, blue: 0.35).opacity(0.55)]
                            : [Color(red: 0.93, green: 0.87, blue: 0.79),
                               Color(red: 0.78, green: 0.84, blue: 0.76)],
                        startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note")
                        .font(.system(size: 84, weight: .light))
                        .foregroundStyle(TweakBoxTheme.primaryText.opacity(0.85))
                }
                .frame(maxWidth: 300, maxHeight: 300)
                .aspectRatio(1, contentMode: .fit)
            }
        }
        .overlay(alignment: .bottom) {
            if let subtitle = controller.currentSubtitle {
                Text(subtitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.black.opacity(0.55),
                                in: RoundedRectangle(cornerRadius: 8))
                    .padding(.bottom, 10)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: TweakBoxTheme.glassRadius,
                                    style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: TweakBoxTheme.glassRadius,
                                  style: .continuous)
            .strokeBorder(TweakBoxTheme.glassStroke(dark: scheme == .dark),
                          lineWidth: 0.8))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
    }

    /// 音频波形条：已播部分强调色，点按跳转。
    @ViewBuilder
    private var waveformBar: some View {
        if !controller.isVideo, !controller.waveform.isEmpty {
            GeometryReader { geo in
                HStack(alignment: .center, spacing: 1.5) {
                    ForEach(Array(controller.waveform.enumerated()), id: \.offset) { offset, peak in
                        Capsule()
                            .fill(Double(offset) / Double(controller.waveform.count)
                                  <= (controller.duration > 0
                                      ? controller.currentTime / controller.duration : 0)
                                  ? TweakBoxTheme.accent
                                  : TweakBoxTheme.secondaryText.opacity(0.45))
                            .frame(height: max(3, CGFloat(peak) * 44))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { location in
                    if controller.duration > 0 {
                        controller.seek(to: controller.duration
                                        * Double(location.x / max(geo.size.width, 1)))
                    }
                }
            }
            .frame(height: 52)
            .padding(.horizontal, TweakBoxTheme.cardPadding)
            .tweakBoxGlassCard()
        }
    }

    private var titleBlock: some View {
        VStack(spacing: 4) {
            Text(controller.title)
                .font(TweakBoxTheme.titleFont)
                .foregroundStyle(TweakBoxTheme.primaryText)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            if !controller.artist.isEmpty {
                Text(controller.artist)
                    .font(TweakBoxTheme.secondaryFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
                    .lineLimit(1)
            }
            if controller.urls.count > 1 {
                Text("%@ / %@".tweakBoxFormat("\(controller.index + 1)", "\(controller.urls.count)"))
                    .font(TweakBoxTheme.captionFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
            }
        }
    }

    private var progressBlock: some View {
        VStack(spacing: 6) {
            Slider(value: Binding(
                        get: { scrubValue ?? controller.currentTime },
                        set: { scrubValue = $0 }),
                   in: 0...max(controller.duration, 0.1)) { editing in
                if !editing, let value = scrubValue {
                    controller.seek(to: value)
                    scrubValue = nil
                }
            }
            .tint(TweakBoxTheme.accent)
            HStack {
                Text(Self.timeText(scrubValue ?? controller.currentTime))
                Spacer()
                Text(Self.timeText(controller.duration))
            }
            .font(TweakBoxTheme.captionFont.monospacedDigit())
            .foregroundStyle(TweakBoxTheme.secondaryText)
        }
        .padding(TweakBoxTheme.cardPadding)
        .tweakBoxGlassCard()
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button { controller.cycleLoopMode() } label: {
                Image(systemName: controller.loopMode.icon)
                    .font(.system(size: 18))
                    .foregroundStyle(controller.loopMode == .off
                        ? TweakBoxTheme.secondaryText : TweakBoxTheme.accent)
                    .frame(width: 44, height: 44)
                    .tweakBoxGlassCard(radius: 22)
                    .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
            }
            .accessibilityLabel(controller.loopMode.title.tweakBoxLocalized)
            Spacer()
            controlButton("backward.end.fill", size: 24, label: "上一首") { controller.previous() }
            controlButton("gobackward.10", size: 24, label: "后退 10 秒") { controller.skip(by: -10) }
            Button { controller.togglePlay() } label: {
                ZStack {
                    Image(systemName: controller.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 62))
                        .foregroundStyle(TweakBoxTheme.accent)
                    if controller.isBuffering {
                        ProgressView().tint(TweakBoxTheme.onAccent)
                    }
                }
            }
            .accessibilityLabel((controller.isPlaying ? "暂停" : "播放").tweakBoxLocalized)
            controlButton("goforward.10", size: 24, label: "前进 10 秒") { controller.skip(by: 10) }
            controlButton("forward.end.fill", size: 24, label: "下一首") { controller.next() }
            Spacer()
            Button { showRateMenu = true } label: {
                Text(Self.rateText(controller.rate))
                    .tweakBoxGlassBarTextButton(prominent: true)
            }
            .accessibilityLabel("倍速".tweakBoxLocalized)
        }
        .padding(.horizontal, 6)
    }

    /// 画中画 / AirPlay / 字幕开关。
    private var mediaTools: some View {
        HStack(spacing: 10) {
            if controller.isVideo, controller.pipPossible {
                toolButton("pip.enter", label: "画中画") {
                    controller.togglePictureInPicture()
                }
            }
            TweakBoxRoutePickerView()
                .frame(width: 44, height: 44)
                .tweakBoxGlassCard(radius: 22)
                .accessibilityLabel("AirPlay")
            if !controller.subtitleCues.isEmpty {
                toolButton(controller.subtitlesOn ? "captions.bubble.fill" : "captions.bubble",
                           label: "字幕") {
                    controller.subtitlesOn.toggle()
                }
            }
        }
    }
    private func toolButton(_ icon: String, label: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(TweakBoxTheme.primaryText)
                .frame(width: 44, height: 44)
                .tweakBoxGlassCard(radius: 22)
        }
        .accessibilityLabel(label.tweakBoxLocalized)
    }

    private func controlButton(_ icon: String, size: CGFloat, label: String,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size))
                .foregroundStyle(TweakBoxTheme.primaryText)
                .frame(width: 48, height: 48)
                .tweakBoxGlassCard(radius: 24)
                .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
        }
        .accessibilityLabel(label.tweakBoxLocalized)
    }

    /// 同目录播放列表，当前项高亮，点按切换。
    private var playlist: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            TweakBoxSectionTitle("播放列表")
            ForEach(Array(controller.urls.enumerated()), id: \.offset) { offset, url in
                Button { controller.select(index: offset) } label: {
                    // 选中只靠行卡底栏同档灰底，图标文字保持主色不叠强调。
                    TweakBoxListRow(title: url.lastPathComponent,
                                    options: .init(selected: offset == controller.index, titleLineLimit: 1)) {
                        TweakBoxGlassFileIcon(
                            icon: offset == controller.index && controller.isPlaying
                                ? "speaker.wave.2.fill"
                                : TweakBoxMediaKind.isVideo(url) ? "film.fill" : "music.note",
                            color: TweakBoxTheme.iconColor)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private static func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private static func rateText(_ rate: Float) -> String {
        rate == 1 ? "1x" : String(format: "%gx", rate)
    }
}

/// AVPlayerLayer 包装，画面等比适配黑底。
private struct TweakBoxVideoLayerView: UIViewRepresentable {
    let player: AVPlayer
    weak var controller: TweakBoxMediaPlayerController?

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        controller?.attachPictureInPicture(layer: view.playerLayer)
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
        }
    }
}

/// AirPlay 路由选择按钮（系统路由面板，按钮外观随主题色）。
private struct TweakBoxRoutePickerView: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor(TweakBoxTheme.primaryText)
        view.activeTintColor = UIColor(TweakBoxTheme.accent)
        view.prioritizesVideoDevices = true
        return view
    }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
