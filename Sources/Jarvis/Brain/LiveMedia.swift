import Foundation

/// A complete Live request for one control. Never treat a transcript substring as authorization.
enum LiveMedia: Equatable, Sendable {
    enum Sound: String, Sendable { case up, down, mute, unmute }
    enum Player: String, Sendable { case play, pause, restart, mute, unmute, louder, quieter }
    case system(Sound)
    case player(Player)
    case clarifyVolume
    case clarifyPlayer

    var intent: String {
        switch self {
        case .system(let action): "macAudio." + action.rawValue
        case .player(let action): "player." + action.rawValue
        case .clarifyVolume: "volumeQuestion"
        case .clarifyPlayer: "playerQuestion"
        }
    }

    private static let leading = ["yeah that's good ", "that's good ", "yeah that's great ", "all right ",
                                  "thank you ", "yeah ", "yep ", "okay ", "ok ", "good ", "great ", "hey ",
                                  "alright ", "beleza ", "legal ", "valeu ", "sim ", "um ", "uh ", "so "]
    private static let polite = ["could you ", "can you ", "would you ", "please ", "por favor ", "pode ", "você pode ", "voce pode "]
    private static let endings = [" right now", " for me", " please", " por favor", " agora", " a little bit", " a little", " a bit"]
    private static let players = ["the video", "this video", "that video", "video", "the clip", "this clip", "the player",
                                  "o vídeo", "esse vídeo", "este vídeo", "o video", "esse video", "este video"]
    private static let play = ["play", "resume", "unpause", "let me watch", "toca", "toque", "reproduz", "reproduza", "continua"]
    private static let pause = ["pause", "stop", "pausa", "pausar"]
    private static let restart = ["restart", "replay", "start over", "reinicia", "reinicie", "recomeça", "recomece"]
    private static let raise = ["turn up", "increase", "raise", "aumenta", "aumentar", "aumente", "sobe"]
    private static let lower = ["turn down", "decrease", "lower", "abaixa", "baixa", "diminui", "diminuir", "diminua"]
    private static let volume = ["the volume", "volume", "the sound", "sound", "o volume", "o som", "som"]
    private static let videoVolume = [
        "the video volume", "video volume", "the video's volume", "the volume of the video", "the volume on the video",
        "the volume of this video", "the volume on this video", "the volume of that video", "the volume on that video",
        "the sound on the video", "the sound of the video", "the volume of the video playing on the screen",
        "o volume do vídeo", "o volume do video", "o som do vídeo", "o som do video", "o volume desse vídeo", "o volume desse video"
    ]
    private static let systemVolume = ["the system volume", "the mac volume", "my mac volume", "my mac's volume",
                                       "system volume", "the volume on my mac", "o volume do mac", "o som do mac"]

    static func parse(_ command: String) -> LiveMedia? {
        guard command.utf8.count <= 186, !command.contains(where: \.isNewline),
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(command) else { return nil }
        var body = LiveSpeech.words(command).joined(separator: " ")
        // A standalone disclaimer followed by a complete request is common in open-mic speech.
        if body.hasPrefix("i don't know um let me watch ") {
            body.removeFirst("i don't know um ".count)
        }
        if body == "i can't hear the video" { return .player(.unmute) }
        guard !LiveSpeech.hasNegation(body) else { return nil }
        for _ in 0..<3 {
            guard let start = leading.first(where: body.hasPrefix) else { break }
            body.removeFirst(start.count)
        }
        for _ in 0..<2 {
            if let start = polite.first(where: body.hasPrefix) { body.removeFirst(start.count) }
            if let end = endings.first(where: body.hasSuffix) { body.removeLast(end.count) }
        }
        guard body.contains(" ") else { return nil }

        func matches(_ verbs: [String], _ objects: [String]) -> Bool {
            verbs.contains { verb in
                let start = verb + " "
                return body.hasPrefix(start) && objects.contains(String(body.dropFirst(start.count)))
            }
        }
        if matches(play, players) { return .player(.play) }
        if matches(pause, players) { return .player(.pause) }
        if matches(restart, players) || ["start the video over", "play the video from the beginning",
                                        "volta pro início do vídeo", "volta pro começo do vídeo"].contains(body) {
            return .player(.restart)
        }
        if matches(["mute", "silencia", "silencie"], players) { return .player(.mute) }
        if matches(["unmute", "turn on the sound on", "turn the sound on for", "tira do mudo", "tirar do mudo", "tire do mudo", "ative o som de"], players)
            || ["i wanna listen to it um it's soundless", "i wanna listen to it it's soundless",
                "i want to hear the video", "i wanna hear the video", "let me hear the video",
                "ligue o som do vídeo", "liga o som do vídeo", "ativa o som do vídeo",
                "tira o vídeo do mudo", "tira o video do mudo", "quero ouvir o vídeo"].contains(body) {
            return .player(.unmute)
        }
        if ["make the video louder", "make this video louder"].contains(body) { return .player(.louder) }
        if ["make the video quieter", "make this video quieter"].contains(body) { return .player(.quieter) }
        if ["turn the volume and play", "turn the volume up and play", "turn up the volume and play",
            "turn the volume and play the video", "turn the volume", "turn up or down the volume"].contains(body)
            || matches(["turn", "change", "set"], videoVolume) { return .clarifyVolume }
        for (names, video) in [(videoVolume, true), (volume + systemVolume, false)] {
            if matches(raise, names) || names.contains(where: { body == "turn \($0) up" || body == "\($0) up" }) {
                return video ? .player(.louder) : .system(.up)
            }
            if matches(lower, names) || names.contains(where: { body == "turn \($0) down" || body == "\($0) down" }) {
                return video ? .player(.quieter) : .system(.down)
            }
        }
        let audio = ["my mac", "the mac", "audio", "the audio", "the volume", "the sound", "sound", "o mac", "o som do mac"]
        if matches(["mute", "silencia", "silencie"], audio) { return .system(.mute) }
        if matches(["unmute", "tira do mudo"], audio) { return .system(.unmute) }
        if ["unmute it", "mute it", "play it", "restart it", "turn on the sound", "tira do mudo"].contains(body) {
            return .clarifyPlayer
        }
        return nil
    }

    /// Used only to prevent a planner from treating an unnamed region or an ad as a player.
    static func requiresPlayerControl(_ text: String) -> Bool {
        let words = Set(LiveSpeech.words(text))
        guard words.isDisjoint(with: ["search", "searching", "find", "pesquise", "procura", "type", "digite"]) else { return false }
        if !words.isDisjoint(with:["soundless", "desmutar", "mudo"]) { return true }
        if words.contains("volume") && !words.isDisjoint(with:["turn","raise","lower","increase","decrease","change","set",
            "up","down","aumentar","aumenta","abaixa","diminui","som","video","vídeo"]) { return true }
        if !words.isDisjoint(with:["mute","unmute"]) && !words.isDisjoint(with:["it","video","vídeo","player","audio","clip"]) {
            return true
        }
        return !words.isDisjoint(with: ["video", "vídeo", "clip", "player"]) &&
            !words.isDisjoint(with: ["pause", "play", "restart", "resume", "rewind", "replay", "pausa", "reinicia", "som", "sound"])
    }
}

/// Presentation-independent, exact AX semantics. A visible play button describes a paused video.
enum PlayerControl: Equatable, Hashable, Sendable {
    case play, pause, mute, unmute, replay, volume, timeline

    static func identify(role: String, title: String) -> PlayerControl? {
        var text = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if role == "AXSlider" {
            switch text {
            case "volume", "volume slider", "video volume", "volume do vídeo", "volume do video": return .volume
            case "seek", "seek slider", "video progress", "video progress bar", "playback position", "timeline",
                 "barra de progresso", "progresso do vídeo", "progresso do video", "posição da reprodução": return .timeline
            default: return nil
            }
        }
        guard role == "AXButton" else { return nil }
        for suffix in [" (k)", " (m)", " (space)", " (espaço)"] where text.hasSuffix(suffix) {
            text.removeLast(suffix.count)
        }
        switch text {
        case "play", "play video", "resume", "reproduzir", "reproduzir vídeo", "tocar": return .play
        case "pause", "pause video", "pausar", "pausar vídeo": return .pause
        case "replay", "replay video", "repetir", "reproduzir novamente": return .replay
        case "mute", "mute video", "mute audio", "silenciar", "desativar som", "desativar o som": return .mute
        case "unmute", "unmute video", "unmute audio", "ativar som", "ativar o som", "reativar som",
             "tirar do mudo", "ativar áudio", "reativar o som": return .unmute
        default: return nil
        }
    }

    struct Value: Equatable, Sendable {
        let number: Double
        let min: Double
        let max: Double

        init?(_ n: Double, min: Double, max: Double) {
            guard min.isFinite, max.isFinite, n.isFinite, max > min, (max - min).isFinite,
                  n >= min, n <= max else { return nil }
            self.number = n
            self.min = min
            self.max = max
        }

        var fraction: Double { (number - min) / (max - min) }
    }

    enum Decision: Equatable {
        case press(PlayerControl)
        case set(PlayerControl, Double)
        case already
        case unavailable
    }

    static func decide(_ action: LiveMedia.Player, controls: [PlayerControl], value: Value?) -> Decision {
        let set = Set(controls)
        guard set.count == controls.count,
              set.intersection([.play, .pause, .replay]).count <= 1,
              set.intersection([.mute, .unmute]).count <= 1 else { return .unavailable }
        switch action {
        case .pause:
            if set.contains(.pause) { return .press(.pause) }
            if set.contains(.play) || set.contains(.replay) { return .already }
        case .play:
            if set.contains(.play) { return .press(.play) }
            if set.contains(.replay) { return .press(.replay) }
            if set.contains(.pause) { return .already }
        case .mute:
            if set.contains(.mute) { return .press(.mute) }
            if set.contains(.unmute) { return .already }
        case .unmute:
            if set.contains(.unmute) { return .press(.unmute) }
            if set.contains(.mute) { return .already }
        case .restart:
            if set.contains(.replay) { return .press(.replay) }
            if set.contains(.timeline), let value {
                return value.fraction == 0 ? .already : .set(.timeline, value.min)
            }
        case .louder, .quieter:
            guard set.contains(.volume), let value else { return .unavailable }
            let increment = (value.max - value.min) * (action == .louder ? 0.1 : -0.1)
            let next = Swift.min(value.max, Swift.max(value.min, value.number + increment))
            return next == value.number ? .already : .set(.volume, next)
        }
        return .unavailable
    }
}

extension PlayerControl {
    static func isCluster(_ items: [(PlayerControl, CGRect)], named: Bool) -> Bool {
        let controls = Set(items.map(\.0))
        guard !controls.isEmpty else { return false }
        let playback = !controls.isDisjoint(with: [.play, .pause, .replay])
        let audio = !controls.isDisjoint(with: [.mute, .unmute, .volume])
        let timeline = controls.contains(.timeline)
        if named { return playback || timeline || audio }
        guard playback && (audio || timeline) || (audio && timeline) else { return false }
        let band = items.reduce(CGRect.null) { $0.union($1.1) }
        return band.height <= 150 && band.width <= 3200
    }

    static func verifiedButton(_ action: LiveMedia.Player, before: PlayerControl, after: PlayerControl) -> Bool {
        // An ended video can expose Replay instead of a seek slider.
        if action == .restart { return before == .replay && after == .pause }
        guard decide(action,controls:[before],value:nil) == .press(before) else { return false }
        return decide(action,controls:[after],value:nil) == .already
    }

    static func verified(kind: PlayerControl, old: Value, target: Double, new: Value) -> Bool {
        guard old.min == new.min, old.max == new.max, (new.min...new.max).contains(target) else { return false }
        if kind == .timeline {
            return target == old.min && new.fraction <= 0.02 && new.number < old.number
        }
        guard kind == .volume, abs(new.number - target) <= 0.03 * (new.max - new.min) else { return false }
        return target > old.number ? new.number > old.number : new.number < old.number
    }
}
