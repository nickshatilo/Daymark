# Building Daymark

Open [Daymark.xcodeproj](../Daymark.xcodeproj) in Xcode. Select **DaymarkMac** for My Mac or **DaymarkMobile** for an iPhone or iPad simulator, then press ⌘R.

For sample events, add `--demo` under **Product → Scheme → Edit Scheme → Run → Arguments**. Demo mode skips system calendar access and discards edits when you quit.

## Signing

### Mac

Sign the app, share extension and widget extension with the same Apple Development identity for shared widget data. Set `DAYMARK_GROUP` to your team ID followed by `.org.daymarkcalendar.Daymark.shared`. The default ad hoc build is suitable for local development but cannot guarantee shared group access. Distribution requires separate signing and notarization.

### iPhone, iPad and Apple Watch

1. Choose a signing team for **DaymarkMobile**, **ShareMobile**, **WidgetsMobile**, **DaymarkWatch** and **DaymarkComplications**.
2. Assign distinct bundle IDs to each target. Keep the extension IDs under the app ID, and the complication ID under the watch app ID.
3. Register one App Group for the iOS app and both iOS extensions. Set `DAYMARK_GROUP` to the registered identifier.
4. Set `WKCompanionAppBundleIdentifier` in the watch target to the iOS app ID.

## Development

The Xcode project is checked in. XcodeGen is needed only to regenerate it after changing project.yml or adding files. The dependency-free Swift package runs the calendar logic tests.

```sh
swift test
xcodebuild -project Daymark.xcodeproj -scheme DaymarkMac -destination 'platform=macOS' build
xcodebuild -project Daymark.xcodeproj -scheme DaymarkMobile -destination 'generic/platform=iOS Simulator' build
```

The DaymarkMobile test scheme includes simulator integration tests. Launch Daymark on an iOS simulator with Calendar and Reminders access and local stores before running Product → Test. Tests use simulator-local entries and a separate event calendar. They verify Focus restoration, two-store edits, stale draft rejection, series splitting and deletion, reminder completion, Keychain storage, watch message handling on iPhone, the shared file, Live Activity creation and dismissal, paginated PDF output and SwiftUI rendering for the supported widget families. They do not verify a provider server or OS gallery placement.

Run the [optional scheduling tests](../Scheduling/README.md) with `node --test Scheduling/server.test.mjs`.

To regenerate the original icon assets, run `swift Tools/Icon.swift` from the repository root.

### Performance checks

Run `Tools/benchmark.sh` on a Mac with a desktop session. It builds an optimized copy of the app and drives the desktop views in an offscreen window with 6,000 synthetic entries. No calendar access or account setup is needed.

Compare runs on the same machine. Navigation timings include layout, display and main-thread delays. They exclude a nominal 10 ms run-loop pause. Compare at the same display scale. The six-step paging checks measure view changes. The Year tests also wait for the requested index. `yearNavigation` measures returns to a cached year and `uncachedYear` measures building a fresh index. The final interaction checks exercise mouse and accessibility targets, resizing, meeting links, drop handling and narrow windows. Idle CPU is measured over 1.8 seconds per view, with 100% representing one core. Typing measures input responsiveness. The search worker is timed separately from the 90 ms typing delay. These checks exclude provider latency, widget publication and live calendar writes.
