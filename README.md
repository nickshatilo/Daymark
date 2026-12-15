# Daymark

A free, MIT-licensed calendar and task planner for macOS 14+, iPhone and iPad on iOS 17+, and Apple Watch on watchOS 10+. Written in Swift and SwiftUI, with no third-party packages, sign-up or subscription.

<img src="Docs/Agenda.png" alt="Compact month and agenda" width="31%"> <img src="Docs/Week.png" alt="Five-day time grid" width="31%"> <img src="Docs/Month.png" alt="Month view" width="31%">

These screenshots use fictional events on the iPhone Duo simulator. See [Design references](Docs/References.md) for the public UI references and [Feature coverage](Docs/Coverage.md) for verification and remaining gaps.

## Start here

Open [Daymark.xcodeproj](Daymark.xcodeproj) in Xcode. Use **DaymarkMac** with My Mac, or **DaymarkMobile** with an iPhone or iPad simulator. Press ⌘R. For a physical iOS device, choose a signing team, assign distinct bundle IDs to the app and both embedded extensions, and register the same App Group for all three. Keep the extension IDs under the app ID, then set DAYMARK_GROUP to the registered group identifier. Also select a signing team for DaymarkWatch and DaymarkComplications. Give them nested bundle IDs and match the watch target’s WKCompanionAppBundleIdentifier to your iOS app ID. For shared widget data on Mac, sign all three Mac targets with the same Apple Development identity and set DAYMARK_GROUP to the team ID followed by .org.daymarkcalendar.Daymark.shared. The default ad hoc build is suitable for local development. It cannot guarantee shared group access. Distribution requires separate signing and notarization.

Choose **All Calendars → Manage Calendars** to connect Calendars or Reminders. You can also use only the local Personal, Work, Family and Tasks lists. Use the switches to pick visible calendars and save them as a named set. Choose a default calendar and task list at the bottom of the form. Automatic first uses the writable system default when visible. It then prefers a visible writable account calendar, another system calendar, or finally local storage. Check the destination in the editor before saving.

### Accounts and sync

Daymark uses EventKit. The operating system handles provider authentication, storage and sync. Enable Calendars on the same account on each device. For these accounts Daymark can only see data made available to Apple Calendar and Reminders. Todoist connects separately.

| Account | Where to connect |
| --- | --- |
| iCloud | Enable Calendars or Reminders in Apple Account → iCloud. |
| Google, Microsoft 365 / Exchange, Outlook.com, Yahoo | Add the account under Internet Accounts on Mac or Calendar Accounts on iPhone and iPad. Turn on Calendars. |
| CalDAV, including compatible Fastmail and Nextcloud configurations | Add an Other / CalDAV account in system settings using your provider's server details. |
| Subscribed calendars | In Apple Calendar on Mac, choose File → New Calendar Subscription. On mobile, use Calendar Accounts → Add Account → Other → Add Subscribed Calendar. |
| Shared, birthday and holiday calendars | Available when the system exposes them. A lock marks a read-only calendar. |

On recent iOS versions Calendar Accounts is in Settings → Apps → Calendar. On older versions look under Settings → Calendar → Accounts. If access was denied, enable full access in Privacy & Security. The app listens for EventKit changes, re-reads on activation and requests a source refresh on launch and every five minutes while the window is active. **Refresh All** requests a refresh immediately. The read timestamp shows when Daymark last read the device store. Only the operating system and provider know when a server acknowledged a change. Provider availability, sync delays, sharing rights and organization policies still apply.

### Calendar mirroring

Under Manage Calendars → Calendar Mirroring, choose two system calendars and save a one-way rule. Open it and select **Save and preview**. Each busy occurrence starting today or in the selected window gets a separate block. The default block says “Blocked Time” and omits the original title, location, notes, link and guests. All-day events, titles and locations are opt-in. The rule reads hidden calendars and events too. It skips free and declined events.

Review before applying. A time change can produce a new block and an obsolete one. Removal is off by default. Review the removal list after calendars have synced. Changes to a preview require a fresh review. Daymark uses an identifier in each block’s notes to recognize it. A provider that strips notes or a user who deletes the identifier can cause duplicates. Editing the block title, location or time can prevent cleanup. Rules run manually on the device where they were created. Removing a rule leaves its blocks in place.

### Calendar feeds

Use Manage Calendars → Calendar subscriptions to follow a read-only HTTPS or webcal feed directly. Daymark uses HTTPS and requires a direct URL without redirects. Subscription addresses go into Keychain. The last successful set of supported events stays in the app sandbox for offline reading. The app checks at launch, on Refresh All and approximately hourly while active. Failed downloads retain the prior data. Unsubscribe to remove the address and cached events. Feeds use the same iCalendar subset as file imports, with a maximum of 10,000 input events, 128 repeating series and 367 days per event.

### Todoist

Under Manage Calendars → Todoist, enter your personal API token from Todoist’s developer settings. Enter it only in the app. Daymark validates the connection before storing the token in Keychain. It fetches active projects and tasks from the [Todoist API](https://developer.todoist.com/api/v1/) and refreshes on launch, manual refresh and the foreground sync cycle. Titles and dates of upcoming tasks may be included in the widget cache.

Select a Todoist project in the new task editor or set an explicit default. Daymark can create, edit, complete and delete active tasks. It checks the current server copy before modifying a task. Complete tasks using the checkbox in the agenda or task list. Use Todoist to remove a due date, change recurrence, move projects, manage alerts or reopen completed tasks. Disconnect removes the Keychain entry and local project selection. It leaves tasks in Todoist. This integration needs a connection, and local templates made from tasks remain until removed.

## Booking links and polls

Use [the optional self-hosted scheduling service](Scheduling/README.md) to publish selected times from Openings. Guests can book an available slot or vote in a poll, then download a confirmed event. The organizer refreshes responses and reviews a draft before saving it. Only the proposed title and times leave the app. Published times are snapshots and do not follow later calendar edits. No service is hosted by this project.

## Shortcuts and Focus

Use Shortcuts to show a date and view, search, draft an item from text, change or list calendar sets, or find visible calendars, daily schedules, overdue tasks, open tasks and the next item. Drafts require review and saving in Daymark. Find Calendar Items returns text and requires device authentication. Queries are limited to the loaded calendar range.

Save sets in Manage Calendars. Use the menu beside a saved set to duplicate it or replace its selection. On Mac, Control-1 shows all calendars and Control-2 through Control-9 switch among the first eight saved sets in alphabetical order. In System Settings → Focus, add the Daymark filter and choose a saved set. The filter temporarily overrides manual visibility. Named widgets show only the intersection of their set and the Focus set when refreshed. If the set is removed, the filtered view stays empty until Focus ends or changes. Alerts are separate from visibility.

## Widgets and extensions

On Mac, right-click the desktop, choose **Edit Widgets**, and search for Daymark. On iOS, use the Home Screen widget gallery or customize the Lock Screen. Open Daymark once and connect calendars first. WidgetKit controls refresh timing. To change the calendar set, event and task filters, heat map, title visibility, weather or action, edit the widget in the system gallery. Choosing a saved set overrides the current app selection. Delete or hide a single item in Daymark to remove it from the upcoming list.

| Widget | Home Screen and desktop | iOS Lock Screen |
| --- | --- | --- |
| Icon, Date | Small each | |
| Date + Calendar | Medium, large | |
| Calendar | Small, medium, large | Rectangular three-week view |
| Up Next | Small, medium | Inline, circular, rectangular |
| Quick Action | Small | Circular |
| Event List + Date | Medium | |
| Event List | Small, medium, large | |
| Event List + Calendar | Medium, large, extra large where supported | |

Quick Action opens an event draft, a task draft, or search. Selecting an upcoming item opens its day. The widget group caches titles, identifiers, times, colors, display filters and forecast values for the current and next month plus a one-week margin. It excludes notes, URLs, locations and guest lists. **Hide Titles** changes widget display. It does not erase the local cache.

On supported iPhones, open a saved timed event and choose **Start Live Activity** within seven hours of its start. Manage Calendars → Live Activities controls automatic tracking and title privacy. One event can be tracked at a time. Automatic starts and switching events require the app in the foreground. ActivityKit controls availability and refresh timing. There is no push server.

Choose **Add to Daymark** from a system share sheet to turn text or a web URL into a draft. The share extension saves to a writable system calendar or reminder list after confirmation. The Dock icon shows the current date while the Mac app is running.

## Apple Watch

The iOS build embeds DaymarkWatch and the watch complication extension. Open Daymark on the watch, grant Calendar or Reminders access and use the ellipsis to switch between Up Next, a seven-day schedule and Tasks. Add the date or next timed item to a supported watch face with circular, inline or rectangular complications. The watch reads EventKit independently. It uses the calendars available on the watch, without phone-only filters, Todoist, app-local calendars or direct subscriptions.

To enable creation and completion, turn on **Allow Watch edits** in Manage Calendars on the paired iPhone. Use + on the watch, dictate or type a quick entry, then review and tap Add. The phone must be reachable and have permission to write to the system default calendar or reminder list. Completion requires an unambiguous matching reminder on the phone. Sync back to the watch depends on Apple’s calendar and reminder services.

## Using Daymark

- On Mac the app starts in Week view. Use the toolbar or the Navigate menu. ⌘G jumps to a date and ⇧⌘T toggles the task pane. The menu bar calendar opens a compact month and agenda. Use ⌘N for an event, ⌘K for a task, ⌘T for today, ⌘F to search and ⌘, to manage calendars. ⌘1 through ⌘7 select Agenda, Day, Week, Month, Quarter, Year and Tasks in order.
- On iPhone or iPad use the lower-left menu to switch views. Tap the handle below the calendar to toggle a week strip. Swipe horizontally to move through dates. Compact Week shows five days starting on the selected date. Larger screens show a full week.
- Tap an empty time slot or double-click a month cell to start an event. Drag a timed item to a new slot or drag a month entry to another date. Drag an agenda item to the mini calendar to reschedule it. On Mac, drag the top or bottom of a timed event in 15-minute steps. Use the context menu to set a duration, move between compatible calendars, duplicate one occurrence without guests, or request deletion. Review the change and choose Save. The editor flags overlaps with visible timed events.
- Use the plus button for quick entry. Review the parsed fields before adding. Editing the sentence again rebuilds the draft. Try **Lunch tomorrow at 1pm for 45m @ Café**, **Planning every other week on Wednesday at 9am for 6 sessions**, **Interview January 4 from 2 to 3:30pm** or **Remind me to order prints Friday at noon**.
- A trailing **/work** or unique prefix picks a writable calendar or list in the editor and draft shortcut. Ambiguous names stay in the title. Quote words to keep them in the title. Try **"Plan Wednesday" on Tuesday at 9am**, **Haircut tomorrow at Quick Cuts 10am alert 30 minutes**, **Piano lessons Tuesdays and Thursdays at 5-6pm until 1/5** or **Family vacation from August 9-18**. Numeric dates use month/day. Start a task with **reminder**, **task**, **todo** or **√**. End it with **!**, **!!** or **!!!** for low, medium or high priority on local lists and Reminders.
- Choose **Repeat** to set an interval, additional weekdays for a weekly series, and an optional end date or total occurrence count. Opening a repeating local event defaults to that occurrence. Saving detaches it. Choose Entire series before editing to change the series from the original start date. A deletion can remove one occurrence, this and future events, or the whole series. Detached events remain separate. Excluded times are absolute and may no longer match after a schedule change. For a repeating account event, choose whether to save or delete only that occurrence or that and all future occurrences.
- On iPhone and iPad, open a saved account event and choose **System Details & Invitations** before making changes. Apple's event screen offers responses and additional editing actions when available for that event and account.
- Save a reusable template from the editor. Right-click the plus on Mac or use the mobile view menu to start from a template. The agenda, time grid and Mac menu bar calendar recognize meeting links in the URL, location and notes. Zoom, Google Meet, Teams, Webex and other supported services get a Join action from ten minutes before the start through the end.
- Choose **Create Jitsi Meet Link** on a timed event with an empty URL to generate a random room address on the device. Share the link only with the intended participants. Joining uses meet.jit.si and its current moderator and sign-in policies. This does not reserve a room or send invitations.
- In an on-device calendar or task list, choose **Add Attachment** for files up to 25 MB each. Select a file to preview it with Quick Look, or use Share to export a copy. The app copies each file into its sandbox. Removing it takes effect when the event is saved. Duplicates share the copy until the last reference is removed. Attachments are excluded from templates, exports, widgets and account sync.
- For local calendars and tasks, choose an alert in the editor. Daymark requests notification access when saving the first alert. It queues the next 56 alerts within a year, refreshes the queue when running, and supports snoozing for 5, 15 or 60 minutes. All-day alerts use 9 AM. Mute individual local calendars under Manage Calendars. Previously snoozed alerts are independent.
- For timed local events, enter travel minutes or estimate a trip from a typed starting address. Estimation sends both places to Apple Maps only when requested. Check the match and choose whether to get a departure alert. Travel time affects conflicts and Openings. Estimates are fixed until recalculated.
- Use **Print Schedule** in the calendar menu or ⌘P on Mac. Choose the date range, item types, color and text size. Export a paginated agenda PDF on either platform or open the macOS print panel. The report includes locations and calendar names, and excludes notes and attendee lists.
- **Openings** in the calendar menu finds free windows over the next seven days from a chosen start, using visible busy events. Select times to share a text summary, or use + to create a draft. Choosing a time does not reserve it. Check hidden calendars and hidden items before sharing.
- Manage Calendars → Display controls duplicate events, declined invitations, hidden items and completed tasks. Use an item's editor or agenda context menu to hide it.
- The Tasks view includes undated tasks. A dated local task can repeat. The task list shows the first outstanding occurrence of each local series in the loaded date range. Calendar views show each date. Completing one occurrence saves a separate completed task and keeps the remaining schedule. Reopen it in Manage Calendars. Enable Show completed tasks to reopen a completed reminder.
- The optional weather section searches for a city and shows up to 14 days of forecast data. [Open-Meteo](https://open-meteo.com/) receives the search and selected city coordinates. The app does not send calendar data or request device location. Review the provider's [terms](https://open-meteo.com/en/terms) before commercial use.

## Data and limitations

Local entries, sets, defaults, templates and optional weather preferences live in the app sandbox under Application Support/Daymark/library.json. Local data stays on that device. A template saved from a connected event creates a local copy of its fields. System events are fetched into memory for the selected year plus 93 days on either side. Search uses the loaded range and visible calendars. System tasks normally come from the incomplete reminders list. Enabling completed tasks includes finished reminders too.

Calendar file import handles UTF-8 .ics files up to 5 MB with basic VEVENT dates, titles, locations, notes, URLs and simple daily, weekly, monthly or yearly recurrence. It imports copies into Personal. Reimporting creates duplicates. Review the skipped count. Supported repeat rules can include INTERVAL, COUNT or UNTIL, and BYDAY for weekly series. Simple EXDATE lists and individual RECURRENCE-ID overrides are supported. Overrides become separate events. Range overrides, duration-only events, unknown time zones and more complex rules are skipped. Local monthly repeats clamp to the last day of a short month. Export includes locally created and imported events, including hidden ones. Subscriptions are excluded. It omits tasks, account calendars, attendees, attachments and alarms.

Daymark supports simple English quick entry. Use the provider calendar to change existing account recurrence rules or manage invitation features that the system editor does not expose. System calendar and reminder alerts depend on the provider and OS notification settings. Direct provider sign-in, account-independent settings sync, external task services beyond Todoist, a custom invitation editor, native Zoom, Teams and Meet creation, provider attachments and live traffic departure updates are outside this release.

## Development

The Xcode project is checked in. XcodeGen is needed only to regenerate it after changing project.yml or adding files. The dependency-free Swift package runs the calendar logic tests.

```sh
swift test
xcodebuild -project Daymark.xcodeproj -scheme DaymarkMac -destination 'platform=macOS' build
xcodebuild -project Daymark.xcodeproj -scheme DaymarkMobile -destination 'generic/platform=iOS Simulator' build
```

The DaymarkMobile test scheme includes simulator integration tests. Launch Daymark on an iOS simulator with Calendar and Reminders access and local stores before running Product → Test. Tests use simulator-local entries and a separate event calendar. They verify Focus restoration, two-store edits, stale draft rejection, series splitting and deletion, reminder completion, Keychain storage, watch message handling on iPhone, the shared file, Live Activity creation and dismissal, paginated PDF output and SwiftUI rendering for the supported widget families. They do not verify a provider server or OS gallery placement.

Add the launch argument `--demo` in Xcode to start with temporary sample data. This mode skips system calendar access and does not persist edits. Quit and remove the argument to resume normal use. To regenerate the original icon assets, run `swift Tools/Icon.swift` from the repository root.

[MIT license](LICENSE)
