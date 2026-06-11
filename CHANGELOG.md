# Changelog

## 1.0.0

- **Initial Release** of Relay: A robust, offline-first background job queue for Dart & Flutter.
- **Persistent Storage**: Utilizes Drift/SQLite to persist jobs across application restarts.
- **Connectivity Monitoring**: Automated queue pause and resume driven by network state updates via `connectivity_plus`.
- **Customizable Retries**: Out-of-the-box support for Fixed, Linear, and Exponential backoff strategies.
- **Job Priorities**: Priority-based execution (`low`, `normal`, `high`) ensuring critical tasks run first.
- **Idempotency Guard**: Optional idempotency keys to prevent duplicate tasks from being enqueued.
- **Event Streaming**: Global stream of events (`Relay.events`) to monitor queue activity (`JobSucceeded`, `JobFailed`, `JobDead`, `QueueDrained`).
- **UI Builders**: Includes `RelayJobBuilder` to easily bind individual job states to Flutter widgets.
- **Responsive Playground**: Neubrutalist interactive UI playground for testing job behaviors across mobile, tablet, and desktop devices.
