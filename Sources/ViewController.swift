import UIKit
import WebKit
import CoreLocation
import AVFoundation

final class ViewController: UIViewController, WKScriptMessageHandler, CLLocationManagerDelegate {
    private var webView: WKWebView!
    private let locationManager = CLLocationManager()
    private let engine = GuidanceEngine()
    private var pageReady = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "nativeNav")
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        webView = WKWebView(frame: view.bounds, configuration: config)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        view.addSubview(webView)

        if let url = Bundle.main.url(forResource: "index", withExtension: "html") {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }

        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = 5
        locationManager.activityType = .automotiveNavigation
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.showsBackgroundLocationIndicator = true

        // Duck music/podcasts for voice prompts instead of stopping them.
        try? AVAudioSession.sharedInstance().setCategory(
            .playback, mode: .voicePrompt, options: [.duckOthers, .mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)

        UIApplication.shared.isIdleTimerDisabled = true
        ExpiryReminder.schedule()
    }

    // MARK: - JS bridge

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            pageReady = true
            startLocation()
            if let days = ExpiryReminder.daysLeft() {
                webView.evaluateJavaScript(
                    "window.__expiryInfo && window.__expiryInfo(\(days))",
                    completionHandler: nil)
            }
        case "startLocation":
            startLocation()
        case "startGuidance":
            if let route = body["route"] as? [String: Any] {
                engine.start(route: route)
                startLocation()
            }
        case "stopGuidance":
            engine.stop()
        case "cameras":
            if let cams = body["cameras"] as? [[String: Any]] {
                engine.setCameras(cams)
            }
        case "speak":
            if let text = body["text"] as? String {
                engine.speak(text, interrupt: body["interrupt"] as? Bool ?? false)
            }
        default:
            break
        }
    }

    private func startLocation() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            locationManager.requestAlwaysAuthorization()
            locationManager.startUpdatingLocation()
        case .authorizedAlways:
            locationManager.startUpdatingLocation()
        default:
            break
        }
    }

    // MARK: - Core Location

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .authorizedWhenInUse ||
           manager.authorizationStatus == .authorizedAlways {
            manager.startUpdatingLocation()
            if manager.authorizationStatus == .authorizedWhenInUse {
                manager.requestAlwaysAuthorization()
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        engine.onFix(loc)
        guard pageReady else { return }
        let js = """
        window.__nativeFix && window.__nativeFix({lat:\(loc.coordinate.latitude),\
        lng:\(loc.coordinate.longitude),accuracy:\(loc.horizontalAccuracy),\
        speed:\(loc.speed),heading:\(loc.course)})
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Transient GPS errors are normal; Core Location keeps trying.
    }
}
