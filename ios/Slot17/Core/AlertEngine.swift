import Foundation

struct AlertSettings: Codable, Equatable {
    // As display/app-config.json, which the server sends: without a server these are what counts (27 November 2026:
    // the app chimed from 22 dB there, the server's level being 35).
    var red = 35.0
    var yellow = 12.0
    var sound = true
    var urgent = true
    var repeatNeeded = false
    var antennaWarning = true
    var linkLostTone = true
    var volume = 1.0
    var beepStyle = BeepStyle.mix
    var keepScreenOn = true
    var autoSleepMinutes = 30
    // Rules the server's settings file can change without an app update.
    var urgentLevel = 50.0
    var urgentGap = 1.0
    var anyGap = 6.0
    var channelGap = 30.0
    var maxAge = 10.0
    var quiet = false
    /// Sound for the aircraft channels (1.8.0); off, a helicopter in the air only shows on the meters.
    var aircraftSound = true
    /// Sound for idle radios (1.11.0): switched on, not talking. Off: they only show, in violet.
    var standbySound = StandbySound.off
    var quietRed = 28.0
    var quietGap = 30.0
    /// The soft call tone: a call pattern from this strength up to the chime level.
    var callLevel = 18.0
    var callGap = 60.0         // per channel
    var callAnyGap = 15.0      // between call tones; never holds back a chime or an urgent beep
    var linkLostAfter = 30.0
    var receiverQuietWindows = 240   // 60 s of 0.25 s detector windows, as the Pi counts them
    var receiverToneRepeat = 300.0
    var summaryWindow = 120.0
    var trackEvery = 10.0
    var recordLocation = true
    /// The Live Activity on the Lock Screen and the CarPlay Dashboard.
    var liveActivity = true
    /// The car computer's faults as notifications from this app (only while the app runs).
    var faultNotices = false
    /// Settings the operator changed in the app; the server's file leaves these alone.
    var overrides: Set<String> = []

    /// Quiet mode raises the chime level and spaces chimes out. Urgent beeps are never changed by it.
    var effectiveRed: Double { quiet ? max(red, quietRed) : red }
    var effectiveAnyGap: Double { quiet ? max(anyGap, quietGap) : anyGap }
    var effectiveChannelGap: Double { quiet ? max(channelGap, quietGap) : channelGap }

    /// Back to the app's own rules, again except for anything the operator set in the app.
    mutating func restoreBuiltInRules() {
        let d = AlertSettings()
        func set<T>(_ key: String, _ path: WritableKeyPath<AlertSettings, T>) {
            if !overrides.contains(key) { self[keyPath: path] = d[keyPath: path] }
        }
        set("red", \.red)
        set("yellow", \.yellow)
        set("urgentLevel", \.urgentLevel)
        set("urgentGap", \.urgentGap)
        set("anyGap", \.anyGap)
        set("channelGap", \.channelGap)
        set("maxAge", \.maxAge)
        set("quietRed", \.quietRed)
        set("quietGap", \.quietGap)
        set("callLevel", \.callLevel)
        set("callGap", \.callGap)
        set("callAnyGap", \.callAnyGap)
        set("linkLostAfter", \.linkLostAfter)
        set("receiverQuietWindows", \.receiverQuietWindows)
        set("receiverToneRepeat", \.receiverToneRepeat)
        set("summaryWindow", \.summaryWindow)
        set("trackEvery", \.trackEvery)
        if yellow > red { yellow = red }
    }

    /// Takes the server's values, except for anything the operator set in the app.
    mutating func apply(_ config: RemoteConfig) {
        func set<T>(_ key: String, _ value: T?, _ path: WritableKeyPath<AlertSettings, T>) {
            if let value, !overrides.contains(key) { self[keyPath: path] = value }
        }
        let r = config.rules
        set("red", r?.redDB, \.red)
        set("yellow", r?.yellowDB, \.yellow)
        set("urgentLevel", r?.urgentDB, \.urgentLevel)
        set("urgentGap", r?.urgentGapS, \.urgentGap)
        set("anyGap", r?.chimeGapAnyS, \.anyGap)
        set("channelGap", r?.chimeGapChannelS, \.channelGap)
        set("maxAge", r?.maxAgeS, \.maxAge)
        set("quietRed", r?.quietRedDB, \.quietRed)
        set("quietGap", r?.quietGapS, \.quietGap)
        set("callLevel", r?.callDB, \.callLevel)
        set("callGap", r?.callGapChannelS, \.callGap)
        set("callAnyGap", r?.callGapAnyS, \.callAnyGap)
        let w = config.warnings
        set("linkLostAfter", w?.linkLostAfterS, \.linkLostAfter)
        set("receiverQuietWindows", w?.receiverQuietWindows, \.receiverQuietWindows)
        set("receiverToneRepeat", w?.receiverToneRepeatS, \.receiverToneRepeat)
        set("summaryWindow", config.marks?.summaryWindowS, \.summaryWindow)
        set("trackEvery", config.location?.trackEveryS, \.trackEvery)
        if yellow > red { yellow = red }
    }

    /// The names of settings that differ, used to remember what the operator changed by hand.
    static func changedKeys(_ a: AlertSettings, _ b: AlertSettings) -> Set<String> {
        var keys: Set<String> = []
        if a.red != b.red { keys.insert("red") }
        if a.yellow != b.yellow { keys.insert("yellow") }
        if a.quietRed != b.quietRed { keys.insert("quietRed") }
        if a.quietGap != b.quietGap { keys.insert("quietGap") }
        return keys
    }
}

extension AlertSettings {
    /// Settings saved by an older version lack the new fields; those keep their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AlertSettings()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T {
            try c.decodeIfPresent(T.self, forKey: key) ?? fallback
        }
        red = try get(.red, d.red); yellow = try get(.yellow, d.yellow); sound = try get(.sound, d.sound)
        urgent = try get(.urgent, d.urgent); repeatNeeded = try get(.repeatNeeded, d.repeatNeeded)
        antennaWarning = try get(.antennaWarning, d.antennaWarning); linkLostTone = try get(.linkLostTone, d.linkLostTone)
        volume = try get(.volume, d.volume); beepStyle = try get(.beepStyle, d.beepStyle)
        keepScreenOn = try get(.keepScreenOn, d.keepScreenOn); autoSleepMinutes = try get(.autoSleepMinutes, d.autoSleepMinutes)
        urgentLevel = try get(.urgentLevel, d.urgentLevel); urgentGap = try get(.urgentGap, d.urgentGap)
        anyGap = try get(.anyGap, d.anyGap); channelGap = try get(.channelGap, d.channelGap)
        maxAge = try get(.maxAge, d.maxAge); quiet = try get(.quiet, d.quiet)
        quietRed = try get(.quietRed, d.quietRed); quietGap = try get(.quietGap, d.quietGap)
        linkLostAfter = try get(.linkLostAfter, d.linkLostAfter)
        receiverQuietWindows = try get(.receiverQuietWindows, d.receiverQuietWindows)
        receiverToneRepeat = try get(.receiverToneRepeat, d.receiverToneRepeat)
        summaryWindow = try get(.summaryWindow, d.summaryWindow); trackEvery = try get(.trackEvery, d.trackEvery)
        recordLocation = try get(.recordLocation, d.recordLocation); overrides = try get(.overrides, d.overrides)
        liveActivity = try get(.liveActivity, d.liveActivity)
        faultNotices = try get(.faultNotices, d.faultNotices)
        callLevel = try get(.callLevel, d.callLevel); callGap = try get(.callGap, d.callGap)
        callAnyGap = try get(.callAnyGap, d.callAnyGap)
        aircraftSound = try get(.aircraftSound, d.aircraftSound)
        standbySound = try get(.standbySound, d.standbySound)
    }
}

enum BeepStyle: String, Codable, CaseIterable, Identifiable {
    case mix = "Over music"
    case duck = "Lower music"
    case prompt = "Voice prompt"
    var id: String { rawValue }
}

enum SoundKind: String, Codable {
    /// `call`: soft, for a radio in a call below the chime level.
    case urgent, chime, call, warning, linkLost
    /// A short blip: the widget's tap was recorded. Not an alert.
    case marked
    /// A soft pip for an idle radio (1.11.0), when the operator chose one. Not an alert, never logged as one.
    case standby
}

/// When idle radios make a sound. They are not radios in use: a beep on every pulse is what users of other
/// detectors hear all day, so it is a choice here, and Off stays the default.
enum StandbySound: String, Codable, CaseIterable, Identifiable {
    case off = "Off"
    case newRadio = "New radio"
    case everyPulse = "Every pulse"
    var id: String { rawValue }
}

/// Decides, step by step from the meter rows, when an idle radio sounds. Pure, so tests can drive it.
/// Every pulse: each time a standby channel's newest pulse is newer than before. New radio: a standby channel not
/// heard for a minute, more radios on a channel than in the last minute, or a channel's radios getting louder.
struct StandbyTicker {
    /// What counts as new again after this long.
    static let newAfter: Double = 60
    /// Never two pips closer than this: radios on different channels pulse within moments of each other.
    static let minGap: Double = 0.6
    /// A channel's idle radios count as there while its newest pulse is at most this old (the Pi's STANDBY_S).
    static let present: Double = 13
    /// A pulse counts as new when its age is at most this, and this much below the age seen before.
    /// Simulated with late pushes (10 minutes, up to 1 s of 4G delay): 1,474 pips for 1,470 pulses, where any
    /// step down of 0.3 s gave 1,812.
    static let freshAge: Double = 2.0
    static let newerBy: Double = 1.0

    private var lastAge: [Int: Double] = [:]
    private var seenAt: [Int: Double] = [:]
    private var most: [Int: (radios: Int, at: Double)] = [:]
    private var lastTrend: [Int: String] = [:]
    private var risingAt: [Int: Double] = [:]
    private var pipAt = -Double.infinity

    /// True when a pip should play now. Run it at every step, also with the sound off, so that switching it on
    /// never sounds for radios already shown.
    mutating func step(_ rows: [MeterRow], mode: StandbySound, now: Double) -> Bool {
        var due = false
        for row in rows {
            // Every channel with a pulse lately, standby or in use (6 in 10 of the pulses of 19 December came on a
            // channel with a match in the last 15 s): its newest pulse decides.
            guard let age = row.pulseAge ?? (row.standby ? row.age : nil), age <= Self.present else { continue }
            let ch = row.ch
            // A new pulse brings the age back near zero. A late push makes an age look up to a second younger than
            // it is, so only a larger step down to a young age counts.
            let newer = age <= Self.freshAge && (lastAge[ch].map { age <= $0 - Self.newerBy } ?? true)
            let back = now - (seenAt[ch] ?? -.infinity) > Self.newAfter
            // The most radios this channel had in the last minute.
            let recent = most[ch].flatMap { now - $0.at <= Self.newAfter ? $0.radios : nil }
            let more = recent.map { row.radios > $0 } ?? false
            if row.radios >= (recent ?? 0) { most[ch] = (row.radios, now) }
            // Getting louder: when it starts, at most once a minute per channel.
            var louder = false
            if row.trend == "rising", lastTrend[ch] != "rising", now - (risingAt[ch] ?? -.infinity) > Self.newAfter {
                risingAt[ch] = now
                louder = true
            }
            lastTrend[ch] = row.trend
            switch mode {
            case .off: break
            case .everyPulse: due = due || newer
            case .newRadio: due = due || back || more || louder
            }
            lastAge[ch] = age
            seenAt[ch] = now
        }
        guard due, now - pipAt >= Self.minGap else { return false }
        pipAt = now
        return true
    }
}

/// What happened with one recognised burst, and why.
struct AlertDecision: Equatable {
    enum Outcome: Equatable {
        case played(SoundKind)
        case silent(String)
    }
    let id: String
    let channel: Int
    let strength: Double?
    let age: Double
    let outcome: Outcome
    var rule: String? = nil
}

/// The web page's sound rule, moved here so it can run with the screen locked.
///
/// Strength alone decides, and it is not a distance or a vehicle test. A new match of at least
/// the urgent level plays the urgent beep with a short gap, and each one gets its own beep with no
/// hold timer. A new red match chimes at most once per channel gap and once per overall gap. All
/// of these come from `AlertSettings`, which the server's settings file can change. A sound that
/// cannot play now is dropped, never queued to play late.
final class AlertEngine {
    private static let seenLimit = 400
    private static let waitingLimit = 120      // as many as the server keeps for a phone that missed some

    /// A match not yet decided. `receivedAt` is set for one that came over Bluetooth: its age counts from then.
    struct Waiting {
        let match: MatchRow
        let frame: Frame?
        let channels: [ChannelRow]
        let scope: String?
        var receivedAt: Double? = nil
    }

    /// Everything the rule depends on at this moment.
    struct Context {
        var now: Double
        var live: Bool
        var mayHold: Bool
        var scope: String?
        var settings: AlertSettings
        var armed: Bool
        var audioProblem: String?
        var mutedUntil: Double
        var age: (Waiting) -> Double
        var play: (SoundKind) -> String?
    }

    private(set) var lastSilenceReason = ""
    private(set) var lastDelay: Double?
    private var waiting: [Waiting] = []
    private var seen = Set<String>()
    private var seenOrder: [String] = []
    private var lastBeep: [Int: Double] = [:]
    private var lastAny = -Double.greatestFiniteMagnitude
    private var lastUrgent = -Double.greatestFiniteMagnitude
    private var lastCall: [Int: Double] = [:]
    private var lastCallAny = -Double.greatestFiniteMagnitude

    var waitingCount: Int { waiting.count }

    func resetContext() {
        waiting.removeAll()
        lastDelay = nil
    }

    func clearWaiting() { waiting.removeAll() }

    /// Takes new matches. Each is remembered by its MatchKey, so one that comes by both routes plays once.
    func ingest(_ matches: [MatchRow], frame: Frame?, channels: [ChannelRow], scope: String?, receivedAt: Double? = nil) {
        for match in matches where !seen.contains(MatchKey.of(match)) {
            remember(MatchKey.of(match))
            waiting.append(Waiting(match: match, frame: frame, channels: channels, scope: scope, receivedAt: receivedAt))
            if waiting.count > Self.waitingLimit { waiting.removeFirst() }
        }
    }

    private func remember(_ id: String) {
        seen.insert(id)
        seenOrder.append(id)
        if seenOrder.count > Self.seenLimit { seen.remove(seenOrder.removeFirst()) }
    }

    private func isUrgent(_ strength: Double?, _ s: AlertSettings) -> Bool {
        guard s.urgent, let db = strength else { return false }
        return db >= s.urgentLevel
    }

    func flush(_ c: Context) -> [AlertDecision] {
        guard c.live else {
            if !c.mayHold { waiting.removeAll() }
            return []
        }
        // A server match without a clock sample has no age yet. With Bluetooth live it must not be decided on that.
        let untimed = waiting.filter { !c.age($0).isFinite }
        waiting.removeAll { !c.age($0).isFinite }
        // Urgent first: an ordinary chime in the same push must not use up the 1 s gap.
        let batch = waiting.enumerated().sorted { a, b in
            let ua = isUrgent(a.element.match.strength, c.settings)
            let ub = isUrgent(b.element.match.strength, c.settings)
            return ua == ub ? a.offset < b.offset : ua
        }.map(\.element)
        waiting = c.mayHold ? untimed : []
        return batch.map { decide($0, c) }
    }

    private func decide(_ p: Waiting, _ c: Context) -> AlertDecision {
        let s = c.settings
        let age = c.age(p)
        lastDelay = age
        func finish(_ outcome: AlertDecision.Outcome) -> AlertDecision {
            if case .silent(let why) = outcome { lastSilenceReason = why } else { lastSilenceReason = "" }
            return AlertDecision(id: p.match.id, channel: p.match.ch, strength: p.match.strength, age: age, outcome: outcome,
                                 rule: p.match.rule)
        }
        func silent(_ why: String) -> AlertDecision { finish(.silent(why)) }

        if p.scope != c.scope { return silent("the link or the detector was not live") }
        if s.repeatNeeded {
            let row = p.channels.first { $0.ch == p.match.ch }
            if (row?.hits60 ?? 0) < 2 { return silent("“repeat needed” is on and this channel matched once") }
        }
        guard let db = p.match.strength else { return silent("the match had no usable strength") }
        let urgent = isUrgent(db, s)
        // A radio in a call below the chime level gets the soft call tone instead of silence.
        let callTier = !urgent && p.match.call == true && db >= s.callLevel && db < s.effectiveRed
        // The red level and Quiet mode govern chimes only; an urgent beep is never held back by them.
        if !urgent && !callTier && db < s.effectiveRed {
            return silent(String(format: "%.1f dB is below the %.0f dB red level%@", db, s.effectiveRed, s.quiet ? " (Quiet mode)" : ""))
        }
        if age > s.maxAge { return silent(String(format: "it reached the phone %.1f s old (limit %.0f s)", age, s.maxAge)) }
        if let problem = c.audioProblem { return silent(problem) }
        if c.now < c.mutedUntil { return silent("muted by the speaker button") }
        if !s.sound { return silent("sound is switched off") }
        if !s.aircraftSound && Aircraft.isAir(p.match.ch) { return silent("an aircraft channel, and sound for aircraft is off") }
        if !c.armed { return silent("sound is not armed") }

        let kind: SoundKind
        if urgent {
            // Only another urgent beep holds this back. On 8 November a 51 dB signal stayed silent
            // because a weak chime had played 14 ms before it, in the previous push.
            if c.now - lastUrgent < s.urgentGap {
                return silent(String(format: "another urgent beep played under %.0f s ago", s.urgentGap))
            }
            kind = .urgent
        } else if callTier {
            if c.now - (lastCall[p.match.ch] ?? -Double.greatestFiniteMagnitude) < s.callGap {
                return silent(String(format: "this channel's call tone played under %.0f s ago", s.callGap))
            }
            if c.now - lastCallAny < s.callAnyGap {
                return silent(String(format: "another call tone played under %.0f s ago", s.callAnyGap))
            }
            if c.now - lastAny < 1 { return silent("another sound played under 1 s ago") }
            if let refused = c.play(.call) { return silent(refused) }
            lastCall[p.match.ch] = c.now
            lastCallAny = c.now
            return finish(.played(.call))
        } else {
            if c.now - (lastBeep[p.match.ch] ?? -Double.greatestFiniteMagnitude) < s.effectiveChannelGap {
                return silent(String(format: "this channel chimed under %.0f s ago", s.effectiveChannelGap))
            }
            if c.now - lastAny < s.effectiveAnyGap {
                return silent(String(format: "another chime played under %.0f s ago", s.effectiveAnyGap))
            }
            kind = .chime
        }
        if let refused = c.play(kind) { return silent(refused) }
        lastBeep[p.match.ch] = c.now
        lastAny = c.now
        if urgent { lastUrgent = c.now }
        return finish(.played(kind))
    }
}
