import Foundation
import CoreLocation
import AVFoundation

/// Native turn-by-turn guidance that keeps running with the screen locked.
/// The web UI plans the route and hands steps + polyline over the JS bridge;
/// this engine tracks progress along the polyline from Core Location fixes
/// and speaks the same staged warnings the web version used.
final class GuidanceEngine {
    struct Step {
        let cum: Double        // metres from route start where the maneuver happens
        let text: String
        let kind: String       // "turn" | "ramp" | "exit"
        let type: String       // OSRM maneuver type
        let modifier: String
    }
    struct Camera {
        let along: Double
        let maxspeed: Int?
    }

    private var pts: [CLLocationCoordinate2D] = []
    private var cum: [Double] = []
    private var total: Double = 0
    private var steps: [Step] = []
    private var cameras: [Camera] = []
    private var announced: Set<String> = []
    private var cameraAnnounced: Set<Int> = []
    private var progress: Double = 0
    private var lastSegment: Int = 0
    private var arrived = false
    private var offRouteStreak = 0
    private var offRouteSpokenAt: Date?
    private(set) var active = false

    private let synth = AVSpeechSynthesizer()

    func start(route: [String: Any]) {
        guard let rawPts = route["pts"] as? [[String: Any]], rawPts.count > 1 else { return }
        pts = rawPts.compactMap { p in
            guard let lat = p["lat"] as? Double, let lng = p["lng"] as? Double else { return nil }
            return CLLocationCoordinate2D(latitude: lat, longitude: lng)
        }
        cum = [0]
        for i in 1..<pts.count {
            cum.append(cum[i - 1] + Self.hav(pts[i - 1], pts[i]))
        }
        total = (route["total"] as? Double) ?? cum.last ?? 0
        steps = ((route["steps"] as? [[String: Any]]) ?? []).map { s in
            Step(cum: s["cum"] as? Double ?? 0,
                 text: s["text"] as? String ?? "",
                 kind: s["kind"] as? String ?? "turn",
                 type: s["type"] as? String ?? "",
                 modifier: s["modifier"] as? String ?? "")
        }
        cameras = []
        announced = []
        cameraAnnounced = []
        progress = 0
        lastSegment = 0
        arrived = false
        offRouteStreak = 0
        offRouteSpokenAt = nil
        active = true
    }

    func setCameras(_ raw: [[String: Any]]) {
        cameras = raw.compactMap { c in
            guard let along = c["along"] as? Double else { return nil }
            return Camera(along: along, maxspeed: c["maxspeed"] as? Int)
        }.sorted { $0.along < $1.along }
    }

    func stop() {
        active = false
        synth.stopSpeaking(at: .immediate)
    }

    func speak(_ text: String, interrupt: Bool) {
        if interrupt { synth.stopSpeaking(at: .immediate) }
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "zh-TW")
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 1.02
        synth.speak(u)
    }

    // MARK: - fix handling

    func onFix(_ loc: CLLocation) {
        guard active, pts.count > 1 else { return }
        let (along, distToRoute, segment) = project(loc.coordinate)
        lastSegment = segment

        // Off route: sustained distance from the polyline. Rerouting itself
        // still happens in the web UI (foreground); in the background we at
        // least tell the driver instead of going silent.
        if distToRoute > 60 {
            offRouteStreak += 1
            if offRouteStreak >= 4 {
                let now = Date()
                if offRouteSpokenAt == nil || now.timeIntervalSince(offRouteSpokenAt!) > 60 {
                    offRouteSpokenAt = now
                    speak("偏離路線，請回到導航畫面重新規劃", interrupt: true)
                }
            }
            return
        }
        offRouteStreak = 0
        progress = max(progress, along)

        let kmh = loc.speed >= 0 ? loc.speed * 3.6 : 0

        if !arrived && total - progress < 40 {
            arrived = true
            speak("已到達目的地", interrupt: true)
            return
        }
        guard !arrived else { return }

        announceNextStep(kmh: kmh)
        announceCamera()
    }

    private func announceNextStep(kmh: Double) {
        guard let info = nextStep() else { return }
        let step = info.step
        if step.type == "depart" || step.type == "arrive" { return }
        let ths = thresholds(kind: step.kind, kmh: kmh)
        var due = false
        for (i, th) in ths.enumerated() {
            let key = "\(info.idx)-\(i)"
            if !announced.contains(key) && info.distTo <= th {
                announced.insert(key)
                due = true
            }
        }
        guard due else { return }
        let dist = Self.fmtDistSpeech(info.distTo)
        let msg: String
        if step.kind == "exit" && info.distTo > 600 {
            msg = "前方 \(dist)，準備下交流道，請\(step.modifier.contains("left") ? "靠左" : "靠右")行駛"
        } else {
            msg = "前方 \(dist)，\(step.text)"
        }
        speak(msg, interrupt: info.distTo <= (step.kind == "exit" ? 300 : 100))
    }

    private func announceCamera() {
        for (i, cam) in cameras.enumerated() {
            let ahead = cam.along - progress
            if ahead >= -15 && ahead <= 300 && !cameraAnnounced.contains(i) {
                cameraAnnounced.insert(i)
                speak("前方三百公尺有測速照相，請依速限行駛", interrupt: false)
                break
            }
        }
    }

    private func nextStep() -> (idx: Int, step: Step, distTo: Double)? {
        for (i, step) in steps.enumerated() {
            if progress < step.cum - 5 || i == steps.count - 1 {
                if progress >= step.cum - 5 && i < steps.count - 1 { continue }
                return (i, step, max(0, step.cum - progress))
            }
        }
        guard let last = steps.last else { return nil }
        return (steps.count - 1, last, max(0, total - progress))
    }

    /// Same staged lead distances as the web version: exits ~2 km out and
    /// earlier at speed, so there is time to change lanes.
    private func thresholds(kind: String, kmh: Double) -> [Double] {
        let v = max(0, kmh) / 3.6
        func stage(_ floor: Double, _ secs: Double, _ cap: Double) -> Double {
            min(cap, max(floor, v * secs))
        }
        switch kind {
        case "exit": return [stage(2000, 65, 3000), stage(1000, 35, 1800), stage(500, 18, 900), stage(250, 8, 400)]
        case "ramp": return [stage(1000, 35, 1800), stage(500, 18, 900), stage(200, 8, 400)]
        default: return [stage(300, 30, 800), stage(80, 10, 250)]
        }
    }

    // MARK: - geometry

    /// Project a coordinate onto the polyline near the last known segment.
    /// Returns (metres along route, metres from route, segment index).
    private func project(_ c: CLLocationCoordinate2D) -> (Double, Double, Int) {
        let n = pts.count - 1
        var bestAlong = progress
        var bestDist = Double.greatestFiniteMagnitude
        var bestSeg = lastSegment
        // search a window around the last segment, widening if nothing fits
        for window in [400, n] {
            let lo = max(0, lastSegment - 20)
            let hi = min(n - 1, lastSegment + window)
            if lo > hi { continue }
            for i in lo...hi {
                let (along, dist) = Self.projectOnSegment(c, pts[i], pts[i + 1], cum[i])
                if dist < bestDist {
                    bestDist = dist
                    bestAlong = along
                    bestSeg = i
                }
            }
            if bestDist < 200 { break }
        }
        return (bestAlong, bestDist, bestSeg)
    }

    private static func projectOnSegment(_ c: CLLocationCoordinate2D,
                                         _ a: CLLocationCoordinate2D,
                                         _ b: CLLocationCoordinate2D,
                                         _ cumA: Double) -> (Double, Double) {
        // local equirectangular metres around a
        let kx = 111_320.0 * cos(a.latitude * .pi / 180)
        let ky = 110_540.0
        let bx = (b.longitude - a.longitude) * kx
        let by = (b.latitude - a.latitude) * ky
        let cx = (c.longitude - a.longitude) * kx
        let cy = (c.latitude - a.latitude) * ky
        let len2 = bx * bx + by * by
        var t = len2 > 0 ? (cx * bx + cy * by) / len2 : 0
        t = max(0, min(1, t))
        let px = bx * t, py = by * t
        let dist = hypot(cx - px, cy - py)
        return (cumA + t * sqrt(len2), dist)
    }

    private static func hav(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let r = 6_371_000.0
        let dLat = (b.latitude - a.latitude) * .pi / 180
        let dLng = (b.longitude - a.longitude) * .pi / 180
        let la1 = a.latitude * .pi / 180
        let la2 = b.latitude * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(la1) * cos(la2) * sin(dLng / 2) * sin(dLng / 2)
        return 2 * r * asin(sqrt(h))
    }

    private static func fmtDistSpeech(_ m: Double) -> String {
        if m >= 1000 {
            let km = (m / 100).rounded() / 10
            return km == km.rounded() ? "\(Int(km)) 公里" : "\(km) 公里"
        }
        let rounded = Int((m / 50).rounded() * 50)
        return "\(max(50, rounded)) 公尺"
    }
}
