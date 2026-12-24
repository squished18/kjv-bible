import Foundation

/// The Kokoro text-to-speech voices the audio was recorded with. The raw value names the files online.
enum Voice: String, CaseIterable, Identifiable {
    case bella = "af_bella", eric = "am_eric", daniel = "bm_daniel"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bella: "Bella"
        case .eric: "Eric"
        case .daniel: "Daniel"
        }
    }

    var description: String {
        switch self {
        case .bella: "American, female"
        case .eric: "American, male"
        case .daniel: "British, male"
        }
    }
}

/// Chapter recordings, one zip per voice and book, shared with the Android app.
let audioBaseURL = URL(string: "https://github.com/squished18/kjv-bible/releases/download/audio-v1")!
