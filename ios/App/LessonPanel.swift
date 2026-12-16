import SwiftUI
import DocumentStore

struct LessonPanel: View {
    @ObservedObject var audio: LessonAudio
    @State private var deleting: LessonClip?
    @State private var confirming = false
    @Environment(\.colorScheme) private var scheme

    private func clock(_ value: Double) -> String {
        let seconds = Int(min(86400,max(0,value)))
        return String(format:"%02d:%02d:%02d",seconds/3600,seconds/60%60,seconds%60)
    }
    var body: some View {
        ZStack {
            Color.clear.frame(width:0,height:0)
            if audio.recording || audio.activeClip != nil || audio.busy || audio.issue != nil || audio.pending != nil {
                HStack(spacing: Space.s4) {
                    if audio.recording {
                        Image(systemName:"mic.fill")
                        Text(verbatim:clock(audio.elapsed)).monospacedDigit()
                        Button { audio.stop() } label: { WorkspaceIcon(key:"audio.stop",symbol:"stop.fill") }
                            .accessibilityIdentifier("audio.stop")
                    } else if audio.activeClip != nil {
                        Button { audio.toggle() } label: {
                            WorkspaceIcon(key:audio.playing ? "audio.pause" : "audio.play",symbol:audio.playing ? "pause.fill" : "play.fill")
                        }
                        Text(verbatim:clock(audio.elapsed)).monospacedDigit().font(.footnote)
                        Slider(value:Binding(get:{audio.elapsed},set:{audio.seek($0)}),in:0...max(0.1,audio.duration))
                            .tint(.primary).accessibilityLabel(Text("audio.seek"))
                        Button { audio.stopPlayback() } label: { WorkspaceIcon(key:"audio.stop",symbol:"xmark") }
                    } else if audio.busy { ProgressView().frame(minHeight:minTouchTarget) }
                    else {
                        Button { audio.libraryVisible = true } label: {
                            Label(LocalizedStringKey(audio.issue ?? "audio.pending"),systemImage:"waveform")
                                .font(.footnote).lineLimit(2)
                        }
                        if audio.pending == nil {
                            Button { audio.issue = nil } label: { WorkspaceIcon(key:"audio.dismiss",symbol:"xmark") }
                        }
                    }
                }
                .buttonStyle(WorkspaceButtonStyle())
                .padding(.horizontal,Space.s8)
                .frame(maxWidth:WorkspaceMetrics.sidebar + minTouchTarget)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius:WorkspaceMetrics.radius))
                .padding(.horizontal,Space.s8)
            }
        }
        .sheet(isPresented:$audio.libraryVisible) { library }
        .task { await audio.reload() }
    }

    private var library: some View {
        NavigationView {
            List {
                Section {
                    Text("audio.privacy").font(.footnote)
                    if let message = audio.issue { Text(LocalizedStringKey(message)).font(.footnote) }
                    if audio.pending != nil {
                        Button("audio.retry") { audio.retry() }
                        Button("audio.discard",role:.destructive) { deleting = nil; confirming = true }
                    } else if audio.recording {
                        Button("audio.stop") { audio.stop() }
                    } else {
                        Button { Task { await audio.start() } } label: { Label("audio.record",systemImage:"mic") }
                            .accessibilityIdentifier("audio.record")
                    }
                }
                Section {
                    Text("audio.help").font(.footnote)
                    if audio.clips.isEmpty { Text("audio.none").foregroundColor(.secondary) }
                    ForEach(audio.clips) { clip in
                        HStack {
                            Button { Task { await audio.play(clip) } } label: {
                                Label {
                                    VStack(alignment:.leading) {
                                        Text(clip.created.formatted(date:.abbreviated,time:.shortened))
                                        Text(verbatim:clock(clip.duration)).font(.footnote).monospacedDigit()
                                    }
                                } icon: { Image(systemName:"play.circle") }
                            }.buttonStyle(.borderless)
                            Spacer()
                            Button { deleting = clip; confirming = true } label: {
                                WorkspaceIcon(key:"audio.delete",symbol:"trash")
                            }.buttonStyle(WorkspaceButtonStyle())
                        }
                    }
                }.disabled(audio.recording)
            }
            .disabled(audio.busy)
            .navigationTitle("audio.title")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("common.ok") { audio.libraryVisible = false } }
            }
            .task { await audio.reload() }
            .alert("audio.confirm", isPresented:$confirming) {
                Button("common.cancel",role:.cancel) {}
                Button("audio.delete",role:.destructive) {
                    if let deleting { Task { await audio.remove(deleting) } }
                    else { audio.discardPending() }
                }
            }
        }.navigationViewStyle(.stack).tint(WorkspacePalette(dark:scheme == .dark).ink)
    }
}
