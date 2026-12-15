# Daymark scheduling

Run this optional, single-organizer service on a host you control. The calendar apps work without it. It runs on Node.js 24+ with built-in SQLite. The SQLite API may emit an experimental warning on some Node versions. No package installation is needed.

## Setup

1. Generate a unique random owner key with a password manager. Use at least 32 random ASCII letters and digits. Keep it private. Anyone holding it can read responses, publish links, select times and delete pages.
2. Run the server as an unprivileged user. Supply DAYMARK_OWNER through your service manager's private environment. Set DAYMARK_DB to an absolute path in a private writable directory on persistent local storage. It defaults to daymark.sqlite in the working directory. Launch one process from the repository root with `node Scheduling/server.mjs`.
3. Put a dedicated HTTPS origin in front of 127.0.0.1 on port 8787 (configurable via PORT). Forward paths and the Authorization header unchanged. Disable caching and request logging for private links, request bodies and headers. Configure rate limits and a 32 KiB request body limit at the proxy. Use a valid TLS certificate. Daymark does not follow redirects.
4. In Daymark, choose **Openings → Booking pages and polls**. Enter the HTTPS origin without a path and the owner key. Daymark stores the key in Keychain on that device. Repeat on other devices. Rotate the key by changing the environment variable, restarting the service and reconnecting your apps.

## Workflow

Select free windows in Openings. Under Booking pages and polls, enter a public title, choose a booking or a poll, and select up to 96 individual future slots within one year. Publish and share the resulting link. Anyone with the link can see the proposal and submit a name. The guest page displays times in the browser's time zone.

A booking accepts the first available choice. For a poll, use **Refresh responses**, compare votes and confirm one time. A confirmed slot blocks overlapping choices on other links on the same server. Guests can return to the link and download the confirmed event as a calendar file. The organizer can choose **Draft confirmed event**, review it and save to a calendar.

## Boundaries and privacy

- Times are snapshots. Review hidden calendars, refresh responses and check for changes before confirming. Neither the server nor the guest page has calendar access. Calendar changes and cancellations do not propagate to links. The organizer must save the final event separately. There is no email delivery or guest authentication. Names can be repeated.
- SQLite stores page identifiers, titles, slots, guest names and responses in plain text. Protect the file and backups. Only the owner API returns guest responses. Each page accepts up to 250 responses.
- Delete a link to revoke access, erase its responses and release any reservation on the server. An event already added to a calendar remains. Disconnecting the app leaves links active. The server removes expired pages and replies on the next API request more than seven days after the final offered slot ends.
- Run `node --test Scheduling/server.test.mjs` to test with a temporary loopback listener and in-memory database.
