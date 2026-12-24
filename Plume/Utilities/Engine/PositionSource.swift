import CoreLocation

/// One reading of where the Mac is, checked before a website receives it.
nonisolated struct SitePosition: Equatable, Sendable {
    /// Degrees north of the equator.
    let latitude: Double
    /// Degrees east of Greenwich.
    let longitude: Double
    /// The radius in meters that contains the Mac.
    let accuracy: Double
    /// Meters above sea level, if known.
    private(set) var altitude: Double?
    /// The altitude's error in meters, if known.
    private(set) var altitudeAccuracy: Double?
    /// The direction of travel in degrees from true north, if known.
    private(set) var heading: Double?
    /// Meters each second, if known.
    private(set) var speed: Double?
    /// When the Mac took the reading.
    let date: Date

    /// Accepts only a usable, recent reading.
    ///
    /// - Parameters:
    ///   - reading: Core Location's value, where a negative number means unknown.
    ///   - now: The time to compare it with.
    init?(_ reading: CLLocation, now: Date = .now) {
        // Core Location often starts with the last place it knew, which can be hours old.
        guard CLLocationCoordinate2DIsValid(reading.coordinate), reading.horizontalAccuracy.isFinite,
            reading.horizontalAccuracy >= 0, abs(now.timeIntervalSince(reading.timestamp)) <= 60
        else { return nil }
        func known(_ value: Double, if valid: Bool) -> Double? { valid && value.isFinite ? value : nil }
        latitude = reading.coordinate.latitude
        longitude = reading.coordinate.longitude
        accuracy = reading.horizontalAccuracy
        altitude = known(reading.altitude, if: reading.verticalAccuracy > 0)
        altitudeAccuracy = known(reading.verticalAccuracy, if: altitude != nil)
        heading = known(reading.course, if: (0..<360).contains(reading.course) && reading.speed > 0)
        speed = known(reading.speed, if: reading.speed >= 0)
        date = reading.timestamp
    }
}

/// What the Mac answers while a website may have its position.
nonisolated enum PositionUpdate: Equatable, Sendable {
    /// A new reading.
    case position(SitePosition)
    /// The Mac can't tell where it is right now, and keeps trying.
    case unavailable
    /// macOS doesn't let Plume use the location. No more updates follow.
    case denied
}

/// Supplies the Mac's position to pages that already have the person's permission.
protocol PositionSource: AnyObject {
    /// Starts reading the position until the caller stops listening.
    ///
    /// - Parameter precise: Whether the website asked for the best accuracy, which uses more power.
    /// - Returns: The newest update each time. Ending the iteration stops the location hardware.
    func updates(precise: Bool) -> AsyncStream<PositionUpdate>
}

/// Reads the position with Core Location, only while a page is listening.
///
/// `CLLocationManager` is the one interface on the Mac that both asks for macOS's permission and takes an accuracy.
/// `CLServiceSession`, which `CLLocationUpdate` relies on for that, isn't available on macOS.
final class MacPosition: PositionSource {
    func updates(precise: Bool) -> AsyncStream<PositionUpdate> {
        let (stream, continuation) = AsyncStream.makeStream(
            of: PositionUpdate.self, bufferingPolicy: .bufferingNewest(1))
        let reader = Reader(precise: precise, continuation)
        continuation.onTermination = { _ in Task { @MainActor in reader.stop() } }
        return stream
    }

    /// One page's use of the location hardware.
    private final class Reader: NSObject, CLLocationManagerDelegate {
        private let manager = CLLocationManager()
        private let updates: AsyncStream<PositionUpdate>.Continuation
        private var started = false
        private var found = false
        private var stopped = false

        init(precise: Bool, _ updates: AsyncStream<PositionUpdate>.Continuation) {
            self.updates = updates
            super.init()
            manager.desiredAccuracy = precise ? kCLLocationAccuracyBest : kCLLocationAccuracyHundredMeters
            manager.distanceFilter = precise ? kCLDistanceFilterNone : 10
            // Core Location reports the current permission as soon as it has a delegate.
            manager.delegate = self
        }

        /// Turns the hardware off for this page.
        func stop() {
            stopped = true
            manager.stopUpdatingLocation()
            manager.delegate = nil
        }

        func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            guard !stopped else { return }
            switch manager.authorizationStatus {
            case .notDetermined: manager.requestWhenInUseAuthorization()
            case .restricted, .denied: refuse()
            default:
                guard !started else { return }
                started = true
                manager.startUpdatingLocation()
            }
        }

        func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
            guard !stopped, let position = locations.last.flatMap({ SitePosition($0) }) else { return }
            found = true
            updates.yield(.position(position))
        }

        func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
            guard !stopped else { return }
            if (error as? CLError)?.code == .denied {
                refuse()
            } else if !found {
                updates.yield(.unavailable)
            }
        }

        private func refuse() {
            updates.yield(.denied)
            updates.finish()
        }
    }
}

#if DEBUG
    /// A fixed, made-up place for tests and previews.
    ///
    /// It never touches Core Location.
    final class FixturePosition: PositionSource {
        /// The accuracy each listener asked for, in order.
        private(set) var requests: [Bool] = []
        /// How many listeners have the position now.
        private(set) var listeners = 0
        private var current: AsyncStream<PositionUpdate>.Continuation?
        private let first: PositionUpdate?

        /// Creates a source.
        ///
        /// - Parameter first: The update every listener gets right away, or nil to send each one with ``send(_:)``.
        init(first: PositionUpdate? = nil) { self.first = first }

        func updates(precise: Bool) -> AsyncStream<PositionUpdate> {
            requests.append(precise)
            listeners += 1
            let (stream, continuation) = AsyncStream.makeStream(of: PositionUpdate.self)
            continuation.onTermination = { [weak self] _ in Task { @MainActor in self?.listeners -= 1 } }
            current = continuation
            if let first { continuation.yield(first) }
            return stream
        }

        /// Delivers an update to the newest listener.
        ///
        /// - Parameter update: The reading or problem to report.
        func send(_ update: PositionUpdate) { current?.yield(update) }

        /// A reading in the middle of the Pacific.
        static let island = SitePosition(
            CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: 1.5, longitude: -157.25), altitude: 3,
                horizontalAccuracy: 25, verticalAccuracy: 4, course: -1, speed: -1, timestamp: .now))
    }
#endif
