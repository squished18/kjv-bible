import SwiftUI

/// Reading settings sheet: text size, theme, reading voice, downloaded audio.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        let audio = model.audio!
        NavigationStack {
            Form {
                Section("Text size") {
                    Slider(value: Binding(get: { model.fontSize }, set: { model.updateFontSize($0) }),
                           in: 14...32, step: 2)
                    Text("In the beginning God created the heaven and the earth.")
                        .font(scriptureFont(model.fontSize))
                        .foregroundStyle(palette.onSurfaceVariant)
                }
                Section("Theme") {
                    Picker("Theme", selection: Binding(get: { model.themeMode }, set: { model.updateTheme($0) })) {
                        ForEach(ThemeMode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    ForEach(Voice.allCases) { v in
                        Button { model.updateVoice(v) } label: {
                            HStack {
                                Image(systemName: model.voice == v ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(palette.primary)
                                Text(v.label).foregroundStyle(.primary)
                                Text(v.description).foregroundStyle(.secondary)
                                Spacer()
                            }
                        }
                    }
                } header: {
                    Text("Reading voice")
                } footer: {
                    // The player bar is hidden behind this sheet, so show download progress and errors here.
                    if let d = audio.download {
                        VStack(alignment: .leading) {
                            Text("\(d.updating ? "Updating" : "Downloading") \(model.bible?.books[d.book].name ?? "") (\(d.voice.label))… \(Int(d.progress * 100))%")
                            ProgressView(value: d.progress)
                        }
                    } else if let error = audio.error {
                        Text(error).foregroundStyle(.red)
                    } else {
                        Text("Audio downloads one book at a time the first time you play it, and updates when newer recordings are published.")
                    }
                }
                Section {
                    HStack {
                        Text("Downloaded audio")
                        Spacer()
                        Text(audio.downloadedBytes == 0 ? "None"
                             : ByteCountFormatter.string(fromByteCount: audio.downloadedBytes, countStyle: .file))
                            .foregroundStyle(.secondary)
                    }
                    Button("Delete downloaded audio", role: .destructive) { audio.deleteAll() }
                        .disabled(audio.downloadedBytes == 0)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Player controls under the reader while a book is downloading or playing.
struct AudioBar: View {
    let bible: Bible
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette

    var body: some View {
        let audio = model.audio!
        if audio.download != nil || audio.nowPlaying != nil || audio.error != nil {
            VStack(spacing: 0) {
                if let d = audio.download { ProgressView(value: d.progress).tint(palette.primary) }
                HStack(spacing: 4) {
                    Button {
                        if let p = audio.nowPlaying, audio.download == nil { model.goTo(p) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title(audio)).font(scriptureFont(16, weight: .semibold)).lineLimit(1)
                            Text(subtitle(audio)).font(.caption).foregroundStyle(palette.onSurfaceVariant).lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(palette.onBackground)
                    }
                    .buttonStyle(.plain)
                    if audio.download == nil && audio.error == nil {
                        Button { audio.togglePause() } label: {
                            Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill").font(.title2).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(audio.isPlaying ? "Pause" : "Play")
                    }
                    Button { audio.stop() } label: {
                        Image(systemName: "xmark").font(.title3).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(audio.download != nil ? "Cancel download" : "Stop")
                }
                .padding(.leading, 16)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
            }
            .background(palette.surfaceVariant)
        }
    }

    private func title(_ audio: AudioController) -> String {
        if let d = audio.download {
            return d.updating ? "Updating \(bible.books[d.book].name) audio…" : "Downloading \(bible.books[d.book].name)…"
        }
        if audio.error != nil { return "Audio unavailable" }
        return audio.nowPlaying.map { bible.label($0) } ?? ""
    }

    private func subtitle(_ audio: AudioController) -> String {
        if let d = audio.download { return "\(d.voice.label) · \(Int(d.progress * 100))%" }
        if let e = audio.error { return e }
        return audio.nowPlayingVoice?.label ?? ""
    }
}
