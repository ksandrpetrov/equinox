# Equinox

Equinox is a free menu bar calendar for macOS. Check your schedule, add events, and join meetings using the calendars already set up on your Mac.

Requires **macOS 26 or later** on a **Mac with Apple silicon**. Available in English and Russian.

[Download on the Mac App Store](https://apps.apple.com/app/id6806746414) · [Support](SUPPORT.md) · [Privacy policy](PRIVACY.md)

![Equinox showing the month grid, upcoming events, and buttons to join video calls](docs/app-store/screenshots/en/01-calendar.png)

## Set up your calendars

1. Open the Equinox panel and click **Continue** below the month to connect your calendars. Choose **Full Access** when macOS asks.
2. Right-click the menu bar icon and open **Preferences → Calendars**. Choose **Visible** or **Hidden** to narrow the list. Use the checkboxes to change which calendars appear in your schedule, including read-only calendars.
3. Click the menu bar icon to open the calendar. To show or hide it from any app, set a global shortcut in **Preferences → Shortcuts**.

If events are missing, check **Preferences → Privacy**. You can change Equinox’s access in **System Settings → Privacy & Security → Calendars**.

Equinox uses EventKit and caches events in memory on your Mac. Events you create or delete sync through your calendar provider if you have syncing enabled.

## Use the calendar

- **Browse your schedule.** Click a day to jump to it in the agenda. Scrolling the agenda updates the selected day in the month grid. Click **All-day** to collapse or expand a day’s group of all-day events.
- **Create an event.** Double-click a day and choose a writable calendar. Set a repeat schedule or an alert under **Date & Time**. Add a venue, meeting link, or agenda under **Location, Link & Notes**.
- **Resume a draft.** Click the arrow on the right edge of the form to collapse it while you check another date. Press `⌘N` to pick up where you left off. The **×** button discards the draft.
- **Review an event.** Click an agenda entry to see its time, location, and your RSVP status. Click another entry to update the open details. The **…** menu in the details lets you copy a meeting link. Use Calendar on your Mac to edit events or respond to invitations.
- **Delete an event.** Open the **…** menu in the event details or right-click its agenda entry, choose **Delete**, then confirm. Deletion requires a writable calendar. For recurring events, Equinox asks you to confirm the selected occurrence.
- **Keep the calendar open.** Pin the panel and drag it into place. If you quit with the pinned panel open, Equinox reopens it at launch.

In **Preferences → Appearance**, choose a panel size, theme, and glass or solid background. Adjust the first day of the week, week numbers, event dots, agenda height, and menu bar clock. You can also hide empty days, event locations, or the entire agenda.

In **Preferences → General**, set the language to **English**, **Русский**, or **System Default**. The change takes effect immediately. You can also launch Equinox at login and pin the panel by default.

### Join a meeting

Equinox looks for meeting links in the event’s location, URL, and notes. Click the camera button in the agenda to join. The optional menu bar indicator appears 30 minutes before a meeting and stays visible while it’s in progress. It skips all-day events and declined invitations.

Supported links include Zoom, Microsoft Teams, Google Meet, Webex, FaceTime, VK Calls, Amazon Chime, GoToMeeting, RingCentral, BigBlueButton, Jitsi, Senfcall, and Workplace. Compatible Zoom, Teams, and Chime links can open directly in the installed app.

### Keyboard shortcuts

Use these shortcuts with the panel open. The arrow keys and Return work when the calendar grid has focus.

| Shortcut | Action |
| --- | --- |
| `T` | Go to today |
| `⇧⌘T` | Go to a specific date (also in the year menu) |
| `⌘N` | Create an event or resume a draft |
| `P` | Pin or unpin the panel |
| `⌘,` | Open Preferences |
| `←` / `→` | Move by a day |
| `↑` / `↓` | Move by a week |
| `⌥←` / `⌥→` | Move by a month |
| `⇧⌥←` / `⇧⌥→` | Move by a year |
| `Return` | Open the event form for the selected day |

### Open a date from another app

Use `equinox://date/yyyy-MM-dd` for a specific date or `equinox://date/now` for today. You can also open these links from Terminal.

```sh
open 'equinox://date/2026-09-29'
open 'equinox://date/now'
```

## Build from source

Install Xcode with the macOS 26 SDK or later. Run these commands from the repository root.

```sh
if [ ! -f Local.xcconfig ]; then
    cp Local.xcconfig.example Local.xcconfig
fi
./run.sh
```

The template defaults to local signing. Git ignores `Local.xcconfig`, so you can keep your signing settings there. The first build needs internet access to fetch the pinned KeyboardShortcuts package.

`./run.sh` builds **Release** in `build/DerivedData`, quits any running copy of Equinox, and launches the new build in the menu bar.

### Run tests

```sh
# Debug unit tests
./scripts/test.sh --configuration Debug --suite unit

# Unit and graphics tests with coverage in Debug and Release
./scripts/test.sh --mode regression
```

The graphics suite uses an isolated AppKit host and requires an active macOS desktop session. Regression results, logs, and coverage reports go to `build/Tests/results/`.

Running `./scripts/test.sh` without arguments starts the full audit, including repeated test runs, Thread Sanitizer, and mutation testing. It can take several hours.

### Project structure

The `equinox` target provides the app entry point. `EquinoxKit` contains the Swift 6 implementation and localized resources.

| Directory | Contents |
| --- | --- |
| [App](equinox/App/) | App lifecycle, shared state, and navigation |
| [Core](equinox/Core/) | Date calculations, month grid, event layout, and meeting link detection |
| [Services](equinox/Services/) | Preferences, macOS integration, and the `CalendarStore` actor that handles EventKit access |
| [UI](equinox/UI/) | AppKit windows, SwiftUI views, and design tokens |
| [equinoxTests](equinoxTests/) | Unit tests for the library |
| [equinoxGraphicsTests](equinoxGraphicsTests/) | Rendering and layout tests using `equinoxGraphicsHost` |

Developer guides in Russian cover [building and signing](BUILD.md), [architecture](ARCHITECTURE.md), [contribution guidelines](AGENTS.md), and [past App Store reviews](APP-STORE-READINESS.md).

## Credits and license

Equinox grew out of Sanjay Madan’s [Itsycal](https://github.com/sfsam/Itsycal) and was rewritten in Swift and SwiftUI.

[MIT License](LICENSE.txt) © 2016 Sanjay Madan.
