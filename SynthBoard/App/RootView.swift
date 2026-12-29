import AVFoundation
import SwiftUI
import UIKit

enum AppTheme {
    static let background = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(hex: 0x121213) : UIColor(hex: 0xF1EFEA)
    })
    static let surface = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(hex: 0x1D1D1F) : UIColor(hex: 0xFCFBF8)
    })
    static let inset = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(hex: 0x161618) : UIColor(hex: 0xF4F2ED)
    })
    static let ink = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(hex: 0xF4F4F5) : UIColor(hex: 0x17171A)
    })
    static let soft = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(hex: 0x9A9AA1) : UIColor(hex: 0x75757D)
    })
    static let hairline = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(hex: 0x333337) : UIColor(hex: 0xE3E0DA)
    })
    static let accent = Color(hex: 0xFF5A24)
}

extension Color {
    init(hex: UInt32) {
        self.init(uiColor: UIColor(hex: hex))
    }
}

final class DemoModel: ObservableObject {
    @Published var text = ""
    @Published var soundOn: Bool {
        didSet {
            guard soundOn != oldValue else { return }
            applySound()
        }
    }
    weak var controller: SynthBoardController?

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: SynthBoardController.soundDefaultsKey) != nil {
            soundOn = defaults.bool(forKey: SynthBoardController.soundDefaultsKey)
        } else {
            soundOn = true
        }
    }

    func attach(_ controller: SynthBoardController) {
        self.controller = controller
        controller.audio.isEnabled = soundOn
        controller.board.setSoundOn(soundOn, notify: false)
        controller.onSoundChange = { [weak self] on in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.soundOn != on { self.soundOn = on }
            }
        }
    }

    func applySound() {
        controller?.audio.isEnabled = soundOn
        controller?.board.setSoundOn(soundOn, notify: false)
        UserDefaults.standard.set(soundOn, forKey: SynthBoardController.soundDefaultsKey)
    }

    func insert(_ inserted: String) { text += inserted }

    func deleteBackward() {
        if !text.isEmpty { text.removeLast() }
    }

    func clear() {
        text = ""
        controller?.resetSession()
    }
}

struct BoardDemoView: UIViewRepresentable {
    @ObservedObject var model: DemoModel
    let appearance: BoardAppearance

    final class Coordinator {
        var controller: SynthBoardController?
        var appearance: BoardAppearance = .day
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SynthBoardView {
        let controller = SynthBoardController(
            palette: BoardPalette.palette(for: appearance),
            soundOn: model.soundOn
        )
        controller.onInsert = { [weak model] inserted in
            DispatchQueue.main.async { model?.insert(inserted) }
        }
        controller.onDelete = { [weak model] in
            DispatchQueue.main.async { model?.deleteBackward() }
        }
        controller.onNextKeyboard = {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
        model.attach(controller)
        context.coordinator.controller = controller
        context.coordinator.appearance = appearance
        return controller.board
    }

    func updateUIView(_ uiView: SynthBoardView, context: Context) {
        if context.coordinator.appearance != appearance {
            context.coordinator.appearance = appearance
            context.coordinator.controller?.setPalette(BoardPalette.palette(for: appearance))
        }
        context.coordinator.controller?.audio.isEnabled = model.soundOn
        if uiView.isSoundOn != model.soundOn {
            uiView.setSoundOn(model.soundOn, notify: false)
        }
    }
}

final class RecordingPlayback: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var playingURL: URL?
    @Published var isPlaying = false
    private var player: AVAudioPlayer?

    func toggle(_ recording: SavedRecording) {
        if playingURL == recording.url, isPlaying {
            stop()
            return
        }
        stop()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let audioPlayer = try AVAudioPlayer(contentsOf: recording.url)
            audioPlayer.delegate = self
            audioPlayer.prepareToPlay()
            player = audioPlayer
            playingURL = recording.url
            if audioPlayer.play() {
                isPlaying = true
            }
        } catch {
            player = nil
            playingURL = nil
            isPlaying = false
        }
    }

    func stop() {
        player?.stop()
        player = nil
        playingURL = nil
        isPlaying = false
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            self.player = nil
            self.playingURL = nil
            self.isPlaying = false
        }
    }
}

struct RootView: View {
    @StateObject private var model = DemoModel()
    @StateObject private var playback = RecordingPlayback()
    @State private var appearance: BoardAppearance = .day
    @State private var recordings: [SavedRecording] = []
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                tryCard
                setupCard
                recordingsCard
                settingsCard
                footer
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppTheme.background.ignoresSafeArea())
        .onAppear { reloadRecordings() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { reloadRecordings() }
        }
        .onReceive(NotificationCenter.default.publisher(for: RecordingStore.didChangeNotification)) { _ in
            reloadRecordings()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("SYNTHBOARD")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .tracking(1.9)
                        .foregroundStyle(AppTheme.accent)
                    Text("A keyboard\nthat makes music.")
                        .font(.system(size: 37, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.ink)
                        .lineSpacing(-4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                ZStack {
                    RoundedRectangle(cornerRadius: 19, style: .continuous)
                        .fill(AppTheme.ink)
                    Image(systemName: "pianokeys")
                        .font(.system(size: 29, weight: .semibold))
                        .foregroundStyle(AppTheme.surface)
                }
                .frame(width: 62, height: 62)
                .rotationEffect(.degrees(3))
            }
            Text("Every key plays a note. Type in any app with a real iOS keyboard that turns your words into music.")
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(AppTheme.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 6)
    }

    private var tryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Try it here")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.ink)
                Spacer()
                Button("Clear") { model.clear() }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(model.text.isEmpty ? AppTheme.soft : AppTheme.accent)
                    .disabled(model.text.isEmpty)
            }

            Group {
                if model.text.isEmpty {
                    Text("Tap the keys below. Letters become notes, punctuation becomes drums, and a space lands on a chord.")
                        .font(.system(size: 15))
                        .foregroundStyle(AppTheme.soft)
                } else {
                    Text(model.text)
                        .font(.system(size: 18, weight: .medium, design: .rounded))
                        .foregroundStyle(AppTheme.ink)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AppTheme.inset))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(AppTheme.hairline, lineWidth: 1))

            BoardDemoView(model: model, appearance: appearance)
                .aspectRatio(KeyboardLayout.boardWidth / KeyboardLayout.boardHeight, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .shadow(color: Color.black.opacity(0.18), radius: 18, x: 0, y: 10)

            Label("Rec saves a WAV take in Recordings when you press REC or STOP.", systemImage: "waveform")
                .font(.system(size: 13))
                .foregroundStyle(AppTheme.soft)
        }
        .cardStyle()
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Use it everywhere")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.ink)
            Text("SynthBoard is a real iOS keyboard extension. It works in Messages, Notes, Safari and every other app, like Gboard.")
                .font(.system(size: 15))
                .foregroundStyle(AppTheme.soft)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 13) {
                setupStep(
                    1, "Add the keyboard",
                    "Open Settings → General → Keyboard → Keyboards → Add New Keyboard… and pick SynthBoard. Tap SynthBoard and turn on Allow Full Access so the keyboard can play sound and save takes to Files. Takes recorded with the keyboard move into this app and its Files folder the next time you open SynthBoard."
                )
                setupStep(
                    2, "Switch to it",
                    "In any app, tap a text field. Tap the globe at the bottom left until SynthBoard appears."
                )
                setupStep(
                    3, "Type and play",
                    "Use the voice keys and knobs to change the sound. Your letters go into the app you are using."
                )
            }

            HStack(spacing: 10) {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    Label("Open Settings", systemImage: "gearshape.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .background(Capsule().fill(AppTheme.ink))
                }
                .buttonStyle(.plain)

                Label("WAV takes in Files", systemImage: "folder")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.soft)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
        }
        .cardStyle()
    }

    private func setupStep(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 26, height: 26)
                .background(Circle().fill(AppTheme.accent.opacity(0.13)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppTheme.ink)
                Text(detail)
                    .font(.system(size: 14))
                    .foregroundStyle(AppTheme.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var recordingsCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .firstTextBaseline) {
                Text("Recordings")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(AppTheme.ink)
                Spacer()
                Text(recordings.isEmpty ? "No takes yet" : "\(recordings.count) saved")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.soft)
            }

            if recordings.isEmpty {
                Text("Tap REC on the board, type a tune, then tap REC or STOP. Each take is saved as a timestamp-named WAV file. Open Files → On My iPhone → SynthBoard → Recordings to find it.")
                    .font(.system(size: 14))
                    .foregroundStyle(AppTheme.soft)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 9) {
                    ForEach(recordings) { recording in
                        recordingRow(recording)
                    }
                }
            }

            Text("Files app → On My iPhone → SynthBoard → Recordings")
                .font(.system(size: 11, weight: .regular, design: .monospaced))
                .foregroundStyle(AppTheme.soft)
        }
        .cardStyle()
    }

    private func recordingRow(_ recording: SavedRecording) -> some View {
        let isPlayingThis = playback.isPlaying && playback.playingURL == recording.url
        return HStack(spacing: 11) {
            Button {
                playback.toggle(recording)
            } label: {
                Image(systemName: isPlayingThis ? "stop.fill" : "play.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppTheme.surface)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(AppTheme.ink))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlayingThis ? "Stop recording" : "Play recording")

            VStack(alignment: .leading, spacing: 2) {
                Text(recording.name)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AppTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                Text("\(formatDuration(recording.duration)) · \(recording.createdAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.soft)
                    .lineLimit(1)
            }
            Spacer(minLength: 2)

            ShareLink(item: recording.url) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.soft)
                    .frame(width: 30, height: 34)
            }
            .accessibilityLabel("Share recording")

            Button {
                if playback.playingURL == recording.url { playback.stop() }
                RecordingStore.delete(recording)
                reloadRecordings()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.soft)
                    .frame(width: 28, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete recording")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(AppTheme.inset))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(AppTheme.hairline, lineWidth: 1))
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Board settings")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.ink)

            HStack {
                Label("Appearance", systemImage: "circle.lefthalf.filled")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(AppTheme.ink)
                Spacer()
                Picker("Appearance", selection: $appearance) {
                    ForEach(BoardAppearance.allCases, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 148)
            }

            Divider().overlay(AppTheme.hairline)

            Toggle(isOn: $model.soundOn) {
                Label("Sound", systemImage: model.soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(AppTheme.ink)
            }
            .tint(AppTheme.accent)

            Text("The globe key is the iOS next-keyboard key. The speaker button toggles sound. iOS needs Allow Full Access for sound in the keyboard and for saving keyboard takes to Files. The board above plays without it.")
                .font(.system(size: 13))
                .foregroundStyle(AppTheme.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    private var footer: some View {
        VStack(spacing: 5) {
            Text("SYNTHBOARD")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .tracking(1.9)
                .foregroundStyle(AppTheme.accent)
            Text("A pocket synth that types.")
                .font(.system(size: 13))
                .foregroundStyle(AppTheme.soft)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
    }

    private func reloadRecordings() {
        recordings = RecordingStore.list()
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let seconds = max(0, Int(duration.rounded()))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private extension View {
    func cardStyle() -> some View {
        self
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(AppTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(AppTheme.hairline, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.04), radius: 10, x: 0, y: 4)
    }
}
