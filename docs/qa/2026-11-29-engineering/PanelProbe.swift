// Offscreen measurement client for the Release EquinoxKit and its isolated XCTest fixtures.
import AppKit
import SwiftUI
@testable import EquinoxKit

@main
@MainActor
enum PanelProbe {
    static func main() {
        let app = NSApplication.shared
        Task { @MainActor in
            do {
                let output = try await run(firstLayoutOnly: CommandLine.arguments.contains("--first-layout-only"))
                let json = try JSONSerialization.data(withJSONObject: output, options: [.sortedKeys])
                print(String(decoding: json, as: UTF8.self))
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                exit(1)
            }
        }
        app.run()
    }

    static func milliseconds(_ start: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    static func usage() -> (cpu: Double, mib: Double) {
        var info = rusage_info_v0()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V0, $0)
            }
        }
        precondition(result == 0)
        var process = rusage()
        precondition(getrusage(RUSAGE_SELF, &process) == 0)
        let seconds = Double(process.ru_utime.tv_sec + process.ru_stime.tv_sec)
        let micros = Double(process.ru_utime.tv_usec + process.ru_stime.tv_usec)
        return (seconds + micros / 1_000_000, Double(info.ri_phys_footprint) / 1_048_576)
    }

    static func run(firstLayoutOnly: Bool) async throws -> [String: Any] {
        let begin = DispatchTime.now().uptimeNanoseconds
        let context = try CalendarTestContext()
        defer { context.cleanUp() }
        let state = context.appState
        let today = CalendarDate(date: context.now, calendar: state.calendar)
        let calendar = SelectableCalendar(id: "work", title: "QA", sourceTitle: "QA", isSelected: true,
                                          colorRed: 0.2, colorGreen: 0.5, colorBlue: 0.8, colorAlpha: 1,
                                          allowsContentModifications: true)
        var days: [CalendarDate: [DayEvent]] = [:]
        let link = "https://zoom.us/j/123"
        let notes = String(repeating: "Review the synthetic agenda before the meeting. ", count: 200) + "\n" + link
        for d in 0..<30 {
            let day = today.addingDays(d)
            days[day] = (0..<8).map { h in
                context.event(start: day.date(in: state.calendar).addingTimeInterval(Double(9+h)*3600),
                              title: "QA \(d) \(h)", notes: h == 0 ? notes : nil)
            }
        }
        let snapshot = StubCalendarEventStore.snapshot(status: .authorized, events: days, calendarEntries: [.calendar(calendar)])
        context.store.readSnapshot = { snapshot }
        await state.waitForInitialization()
        precondition(state.events.eventsByDate.count == 30)
        let initTime = milliseconds(begin)
        state.preferences.hasSeenShortcutTip = true
        state.panel.isPanelVisible = true
        let panel = MainPanelView(appState: state)
        let startPanel = DispatchTime.now().uptimeNanoseconds
        let host = NSHostingView(rootView: panel)
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 760),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        precondition(host.fittingSize.width > 0)
        let firstPanel = milliseconds(startPanel)
        defer { window.contentView = nil }
        if firstLayoutOnly {
            return ["screens": NSScreen.screens.count, "startup_fixture_ms": initTime,
                    "first_panel_layout_ms": firstPanel]
        }
        // Let asynchronously published layout and fetch results settle before sampling.
        try await Task.sleep(for: .milliseconds(250))
        let before = usage()
        var navigation: [Double] = []
        var details: [Double] = []
        var sync: [Double] = []
        for i in 0..<14 {
            let day = today.addingDays(i % 7)
            var start = DispatchTime.now().uptimeNanoseconds
            await state.events.syncFromCalendarStore()
            let snapshotTime = milliseconds(start)
            start = DispatchTime.now().uptimeNanoseconds
            state.selectDate(day)
            host.layoutSubtreeIfNeeded()
            let dateTime = milliseconds(start)
            precondition(state.events.selectedDate == day)
            let event = days[day]![0]
            start = DispatchTime.now().uptimeNanoseconds
            let detail = NSHostingView(rootView: EventDetailView(appState: state, event: event, metrics: .metrics(for: .medium)))
            detail.frame = NSRect(x: 0, y: 0, width: 380, height: 760)
            detail.layoutSubtreeIfNeeded()
            precondition(detail.fittingSize.width > 0)
            let detailTime = milliseconds(start)
            if i >= 4 {
                navigation.append(dateTime)
                details.append(detailTime)
                sync.append(snapshotTime)
            }
            await Task.yield()
        }
        let active = usage()
        try await Task.sleep(for: .seconds(1))
        let idleStart = usage()
        let sleepStart = DispatchTime.now().uptimeNanoseconds
        try await Task.sleep(for: .seconds(5))
        let idleElapsed = milliseconds(sleepStart) / 1000
        let idleEnd = usage()
        return ["screens": NSScreen.screens.count, "startup_fixture_ms": initTime,
                "first_panel_layout_ms": firstPanel, "date_layout_ms": navigation,
                "detail_layout_ms": details, "snapshot_ms": sync,
                "active_cpu_s": active.cpu-before.cpu, "active_footprint_mib": active.mib,
                "idle_cpu_pct": 100*(idleEnd.cpu-idleStart.cpu)/idleElapsed,
                "idle_footprint_mib": idleEnd.mib, "idle_elapsed_s": idleElapsed]
    }
}
