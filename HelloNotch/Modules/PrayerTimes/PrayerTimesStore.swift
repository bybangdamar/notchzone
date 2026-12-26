import AppKit
import Combine
import Foundation
import UserNotifications

final class PrayerTimesStore: ObservableObject {
    @Published private(set) var todaySchedule: [PrayerEntry] = []
    @Published private(set) var nextPrayer: PrayerEntry?
    @Published private(set) var countdownText: String = "--"
    @Published private(set) var isReminderGlowActive: Bool = false
    @Published private(set) var activeReminderEntry: PrayerEntry?

    private let settings: AppSettings
    private var tickTimer: Timer?
    private var settingsCancellable: AnyCancellable?
    private var lastCalculatedDayKey: String = ""
    private var lastConfigSignature: String = ""
    private var cachedTomorrowDayKey: String = ""
    private var cachedTomorrowFajr: PrayerEntry?
    private var currentTickInterval: TimeInterval = 0
    private var lastSentReminderKey: String = ""
    private var dismissedReminderKeys: Set<String> = []

    var selectedCity: PrayerCity {
        PrayerCity.allCities.first(where: { $0.id == settings.prayerCityID }) ?? .defaultCity
    }

    var activeLocationName: String {
        if settings.prayerUseCustomCoordinates {
            return String(format: "%.2f, %.2f", settings.prayerCustomLatitude, settings.prayerCustomLongitude)
        }
        return selectedCity.name
    }

    var activeCoordinates: (latitude: Double, longitude: Double, timeZone: TimeZone) {
        if settings.prayerUseCustomCoordinates {
            return (
                latitude: max(-66.0, min(66.0, settings.prayerCustomLatitude)),
                longitude: max(-180.0, min(180.0, settings.prayerCustomLongitude)),
                timeZone: .current
            )
        }
        let city = selectedCity
        return (city.latitude, city.longitude, city.timeZone)
    }

    var collapsedIndicatorText: String? {
        guard settings.enablePrayerTimes,
              settings.prayerShowCollapsedIndicator,
              let nextPrayer else { return nil }
        return "\(nextPrayer.prayer.title) \(nextPrayer.formattedTime)"
    }

    init(settings: AppSettings = .shared) {
        self.settings = settings
        recalculateIfNeeded(force: true)
        updateMonitoringState()

        settingsCancellable = settings.objectWillChange
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.recalculateIfNeeded()
                self?.updateMonitoringState()
            }
    }

    deinit {
        stopMonitoring()
    }

    func stopMonitoring() {
        tickTimer?.invalidate()
        tickTimer = nil
        currentTickInterval = 0
    }

    func dismissReminder() {
        if let target = activeReminderEntry ?? nextPrayer {
            let key = "\(lastCalculatedDayKey)-\(target.prayer.rawValue)-\(settings.prayerReminderOffsetMinutes)"
            dismissedReminderKeys.insert(key)
        }
        isReminderGlowActive = false
        activeReminderEntry = nil
    }

    func selectCity(_ city: PrayerCity) {
        settings.prayerUseCustomCoordinates = false
        settings.prayerCityID = city.id
        recalculateIfNeeded(force: true)
    }

    func recalculateIfNeeded(force: Bool = false) {
        let now = Date()
        let coords = activeCoordinates
        let dayKey = Self.dayKey(for: now, timeZone: coords.timeZone)
        let configSig = "\(settings.prayerCityID)|\(settings.prayerUseCustomCoordinates)|\(settings.prayerCustomLatitude)|\(settings.prayerCustomLongitude)|\(settings.prayerCalculationMethod.rawValue)"

        if dayKey != lastCalculatedDayKey {
            dismissedReminderKeys.removeAll()
            cachedTomorrowDayKey = ""
            cachedTomorrowFajr = nil
        }

        if force || dayKey != lastCalculatedDayKey || configSig != lastConfigSignature || todaySchedule.isEmpty {
            todaySchedule = PrayerTimesCalculator.calculateSchedule(
                for: now,
                latitude: coords.latitude,
                longitude: coords.longitude,
                timeZone: coords.timeZone,
                method: settings.prayerCalculationMethod
            )
            lastCalculatedDayKey = dayKey
            lastConfigSignature = configSig
            cachedTomorrowDayKey = ""
            cachedTomorrowFajr = nil
        }

        updateNextPrayerAndReminder(now: now, coords: coords)
        updateMonitoringState()
    }

    private func updateMonitoringState() {
        guard settings.enablePrayerTimes else {
            stopMonitoring()
            isReminderGlowActive = false
            return
        }

        // After Isha (when next prayer is > 90m away and tomorrow's Fajr), slow polling down to 5 minutes to save CPU/battery.
        let now = Date()
        let isPostIshaIdle: Bool = {
            guard let next = nextPrayer,
                  next.prayer == .fajr,
                  next.date.timeIntervalSince(now) > 5400 else {
                return false
            }
            return true
        }()
        let desiredInterval: TimeInterval = isPostIshaIdle ? 300.0 : 30.0

        if tickTimer == nil || currentTickInterval != desiredInterval {
            tickTimer?.invalidate()
            currentTickInterval = desiredInterval
            let timer = Timer(timeInterval: desiredInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.recalculateIfNeeded()
                }
            }
            timer.tolerance = isPostIshaIdle ? 30.0 : 5.0
            RunLoop.main.add(timer, forMode: .common)
            tickTimer = timer
        }
    }

    private func updateNextPrayerAndReminder(
        now: Date,
        coords: (latitude: Double, longitude: Double, timeZone: TimeZone)
    ) {
        let upcoming = todaySchedule.first { $0.prayer.isObligatoryPrayer && $0.date > now }
        let target: PrayerEntry?

        if let upcoming {
            target = upcoming
        } else {
            // After Isha: cache tomorrow's Fajr so we don't recalculate every tick.
            let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86400)
            let tomorrowKey = Self.dayKey(for: tomorrow, timeZone: coords.timeZone)
            if cachedTomorrowDayKey != tomorrowKey || cachedTomorrowFajr == nil {
                let tomorrowSchedule = PrayerTimesCalculator.calculateSchedule(
                    for: tomorrow,
                    latitude: coords.latitude,
                    longitude: coords.longitude,
                    timeZone: coords.timeZone,
                    method: settings.prayerCalculationMethod
                )
                cachedTomorrowDayKey = tomorrowKey
                cachedTomorrowFajr = tomorrowSchedule.first(where: { $0.prayer == .fajr })
            }
            target = cachedTomorrowFajr
        }

        nextPrayer = target

        guard let target else {
            countdownText = "--"
            isReminderGlowActive = false
            activeReminderEntry = nil
            return
        }

        let remainingSeconds = max(0, target.date.timeIntervalSince(now))
        countdownText = Self.formatCountdown(seconds: remainingSeconds)

        // Reminder window check
        let offsetSeconds = Double(settings.prayerReminderOffsetMinutes) * 60.0
        let reminderKey = "\(lastCalculatedDayKey)-\(target.prayer.rawValue)-\(settings.prayerReminderOffsetMinutes)"
        let secondsUntilReminder = remainingSeconds - offsetSeconds

        let glowWindowActive = settings.prayerShowNotchGlow
            && !dismissedReminderKeys.contains(reminderKey)
            && secondsUntilReminder <= 0
            && remainingSeconds > 0
            && remainingSeconds <= max(180, offsetSeconds + 60)
        isReminderGlowActive = glowWindowActive
        activeReminderEntry = glowWindowActive ? target : nil

        if (settings.prayerNotificationAlert || settings.prayerNotificationSound),
           secondsUntilReminder <= 0,
           secondsUntilReminder > -90,
           lastSentReminderKey != reminderKey {
            lastSentReminderKey = reminderKey
            sendNotification(for: target, offsetMinutes: settings.prayerReminderOffsetMinutes)
        }
    }

    private func sendNotification(for entry: PrayerEntry, offsetMinutes: Int) {
        if settings.prayerNotificationSound {
            NSSound(named: "Tink")?.play()
        }
        guard settings.prayerNotificationAlert,
              Bundle.main.bundleURL.pathExtension == "app" else { return }

        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            if offsetMinutes == 0 {
                content.title = "\(entry.prayer.title) Time"
                content.body = "It is now \(entry.prayer.title) (\(entry.formattedTime)) in \(self.activeLocationName)."
            } else {
                content.title = "\(entry.prayer.title) in \(offsetMinutes)m"
                content.body = "\(entry.prayer.title) begins at \(entry.formattedTime) in \(self.activeLocationName)."
            }
            if self.settings.prayerNotificationSound {
                content.sound = .default
            }

            let request = UNNotificationRequest(
                identifier: "id.hello.notch.prayer.\(UUID().uuidString)",
                content: content,
                trigger: nil
            )
            center.add(request) { _ in }
        }
    }

    private static func formatCountdown(seconds: TimeInterval) -> String {
        let totalMinutes = Int(ceil(seconds / 60.0))
        if totalMinutes < 60 {
            return "\(max(1, totalMinutes))m"
        }
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        if mins == 0 {
            return "\(hours)h"
        }
        return "\(hours)h \(mins)m"
    }

    private static func dayKey(for date: Date, timeZone: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
