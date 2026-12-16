import AVFoundation
import Combine
import DocumentStore
import UIKit

struct LessonMark: Sendable {
    let page: Int32
    let cue: LessonCue
}

/// 一个文档的所有视图共享一台录音机。时钟取自实际音频设备，UI 轮询仅刷新计时和当前笔画。
@MainActor
final class LessonAudio: NSObject, ObservableObject {
    private weak var editor: EditingDocument?
    private static weak var owner: LessonAudio?
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var playbackURL: URL?
    private var timeline = [LessonMark]()
    private var timer: Task<Void, Never>?
    private var saving: Task<Void, Error>?
    private var ticket = UUID()
    private var catalogRequest = UUID()
    private var started = Date()
    private var recordingID = UUID()
    @Published private(set) var clips: [LessonClip] = []
    @Published private(set) var activeClip: LessonClip?
    @Published private(set) var elapsed = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var playing = false
    @Published private(set) var recording = false
    @Published private(set) var busy = false
    @Published private(set) var pending: URL?
    @Published var issue: String?
    @Published var libraryVisible = false
    var currentCue: LessonCue? {
        guard let recorder, recorder.isRecording else { return nil }
        return LessonCue(id:recordingID,time:recorder.currentTime)
    }
    init(editor: EditingDocument) {
        self.editor = editor
        super.init()
        NotificationCenter.default.addObserver(self,selector:#selector(interruption(_:)),
            name:AVAudioSession.interruptionNotification,object:nil)
    }
    @objc nonisolated private func interruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              raw == AVAudioSession.InterruptionType.began.rawValue else { return }
        Task { @MainActor [weak self] in
            guard let self, self.recording || self.activeClip != nil else { return }
            try? await self.finishForExit()
            if self.issue == nil { self.issue = "audio.interrupted" }
        }
    }
    private func folder() throws -> URL {
        guard let editor, let id = UUID(uuidString: editor.id) else { throw DocumentStoreError.invalidIdentity }
        let parent = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let dir = parent.appendingPathComponent("PendingLessons").appendingPathComponent(id.uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        return dir
    }
    func reload() async {
        guard !recording, !busy, let editor else { return }
        let request = UUID()
        catalogRequest = request
        do {
            let list = try await editor.lessonList()
            guard !Task.isCancelled, !recording, !busy, request == catalogRequest else { return }
            clips = list
            let files = try FileManager.default.contentsOfDirectory(at:folder(),includingPropertiesForKeys:nil)
            pending = files.first { url in
                guard url.pathExtension == "m4a", let id = UUID(uuidString:url.deletingPathExtension().lastPathComponent) else { return false }
                return !clips.contains(where: { $0.id == id })
            }
        } catch {
            if !Task.isCancelled && request == catalogRequest { issue = "audio.error" }
        }
    }
    private func release() {
        timer?.cancel()
        timer = nil
        if Self.owner === self {
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
            Self.owner = nil
        }
    }
    private func tick() {
        timer?.cancel()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds:100_000_000) } catch { return }
                guard let self else { return }
                if let recorder = self.recorder {
                    if !recorder.isRecording || recorder.currentTime >= 21600 {
                        self.stop()
                        return
                    }
                    self.elapsed = recorder.currentTime
                } else if let player = self.player, self.playing {
                    if !player.isPlaying {
                        self.playing = false
                        self.elapsed = self.duration
                        self.editor?.playingCue = nil
                    } else { self.follow(player.currentTime) }
                }
            }
        }
    }
    func start() async {
        guard !busy, !recording, pending == nil else { return }
        stopPlayback()
        guard Self.owner == nil else { issue = "audio.conflict"; return }
        let session = AVAudioSession.sharedInstance()
        let request = UUID()
        ticket = request
        busy = true
        issue = nil
        let granted = await withCheckedContinuation { continuation in
            session.requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard ticket == request else { return }
        busy = false
        guard granted else { issue = "audio.denied"; return }
        guard Self.owner == nil, UIApplication.shared.applicationState == .active, editor != nil else {
            issue = "audio.conflict"; return
        }
        do {
            Self.owner = self
            try session.setCategory(.record,mode:.default)
            try session.setActive(true)
            recordingID = UUID()
            let url = try folder().appendingPathComponent(recordingID.uuidString + ".m4a")
            let device = try AVAudioRecorder(url:url, settings:[
                AVFormatIDKey:kAudioFormatMPEG4AAC, AVSampleRateKey:44100.0, AVNumberOfChannelsKey:1, AVEncoderBitRateKey:64000
            ])
            guard device.record() else { throw DocumentStoreError.recoveryConflict }
            started = Date()
            recorder = device
            recording = true
            libraryVisible = false
            elapsed = 0
            tick()
        } catch { release(); issue = "audio.error" }
    }
    func stop() {
        guard let device = recorder else { return }
        let url = device.url
        device.stop()
        recorder = nil
        recording = false
        release()
        pending = url
        retry()
    }
    func retry() {
        guard let url = pending, !busy, let editor,
              let id = UUID(uuidString:url.deletingPathExtension().lastPathComponent) else { return }
        catalogRequest = UUID()
        busy = true
        issue = nil
        let date = id == recordingID ? started : (try? url.resourceValues(forKeys:[.creationDateKey]).creationDate) ?? Date()
        saving = Task {
            defer { busy = false; saving = nil }
            do {
                let seconds = try await Task.detached { try AVAudioPlayer(contentsOf:url).duration }.value
                let clip = LessonClip(id:id,created:date,duration:seconds)
                try await editor.storeLesson(clip,adding:url)
                clips.insert(clip,at:0)
                pending = nil
                try? FileManager.default.removeItem(at:url)
            } catch {
                issue = "audio.preserved"
                throw error
            }
        }
    }
    func discardPending() {
        guard let pending, !busy else { return }
        do { try FileManager.default.removeItem(at:pending); self.pending = nil; issue = nil }
        catch { issue = "audio.error" }
    }
    func finishForExit() async throws {
        ticket = UUID()
        catalogRequest = UUID()
        if saving == nil { busy = false }
        if recording { stop() }
        stopPlayback()
        if let saving { try await saving.value }
    }
    func remove(_ clip: LessonClip) async {
        guard !busy, !recording, let editor else { return }
        catalogRequest = UUID()
        stopPlayback()
        busy = true
        defer { busy = false }
        do {
            try await editor.storeLesson(clip,adding:nil)
            clips.removeAll { $0.id == clip.id }
        } catch { issue = "audio.error" }
    }
    func play(_ clip: LessonClip) async {
        guard !busy, !recording, let editor else { return }
        stopPlayback()
        guard Self.owner == nil else { issue = "audio.conflict"; return }
        let request = UUID()
        ticket = request
        busy = true
        issue = nil
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        defer {
            if ticket == request { busy = false }
            if playbackURL != url { try? FileManager.default.removeItem(at:url) }
        }
        do {
            let marks = try await editor.extractLesson(clip,to:url)
            guard ticket == request else { return }
            guard Self.owner == nil else { issue = "audio.conflict"; return }
            Self.owner = self
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback,mode:.spokenAudio)
            try session.setActive(true)
            let device = try AVAudioPlayer(contentsOf:url)
            guard device.duration.isFinite, device.duration > 0, device.play() else { throw DocumentStoreError.corruptRecord }
            timeline = marks
            player = device
            playbackURL = url
            duration = device.duration
            elapsed = 0
            activeClip = clip
            playing = true
            libraryVisible = false
            tick()
        } catch {
            if ticket == request { release(); issue = "audio.error" }
        }
    }
    private func follow(_ time: Double) {
        elapsed = time
        var low = 0, high = timeline.count
        while low < high {
            let mid = (low + high) / 2
            if timeline[mid].cue.time <= time { low = mid + 1 } else { high = mid }
        }
        guard let editor else { return }
        let mark = low > 0 ? timeline[low-1] : nil
        guard editor.playingCue != mark?.cue else { return }
        if let mark, editor.pageIndex != mark.page { try? editor.navigate(to:mark.page) }
        editor.playingCue = mark?.cue
    }
    func seek(_ time: Double) {
        guard let player, time.isFinite else { return }
        player.currentTime = min(duration,max(0,time))
        follow(player.currentTime)
    }
    func toggle() {
        guard let player else { return }
        if playing { player.pause(); playing = false }
        else {
            if elapsed >= duration { seek(0) }
            playing = player.play()
            if !playing { issue = "audio.error" }
        }
    }
    func stopPlayback() {
        guard player != nil else { return }
        player?.stop()
        player = nil
        if let url = playbackURL { try? FileManager.default.removeItem(at:url) }
        playbackURL = nil
        playing = false
        activeClip = nil
        timeline = []
        editor?.playingCue = nil
        release()
    }
}
