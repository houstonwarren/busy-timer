import Foundation

/// A secondary copy of workout history stored outside the app's sandbox
/// so history survives reinstalls and syncs across devices.
@MainActor
protocol HistoryBackup: AnyObject {
    func read() -> Data?
    func write(_ data: Data)
    func startObserving(_ onChange: @escaping @MainActor (_ isInitialSync: Bool) -> Void)
}

/// Stores the history JSON in iCloud Key-Value Storage so workouts sync across
/// devices signed into the same Apple Account and survive app deletion.
@MainActor
final class CloudKeyValueBackup: HistoryBackup {
    private let store: NSUbiquitousKeyValueStore
    private let key: String
    private let notificationCenter: NotificationCenter
    private var observer: NSObjectProtocol?

    init(
        store: NSUbiquitousKeyValueStore = .default,
        key: String = "workout-history",
        notificationCenter: NotificationCenter = .default
    ) {
        self.store = store
        self.key = key
        self.notificationCenter = notificationCenter
    }

    deinit {
        if let observer {
            notificationCenter.removeObserver(observer)
        }
    }

    /// Return the stored history JSON bytes, or nil if this key has never been written.
    func read() -> Data? {
        store.data(forKey: key)
    }

    /// Save the history JSON bytes to iCloud Key-Value Storage and request a sync.
    func write(_ data: Data) {
        store.set(data, forKey: key)
        store.synchronize()
    }

    /// Listen for remote iCloud changes to this key and request an initial sync.
    /// - Initial sync notifications invoke `onChange(true)` so the store merges local and cloud history.
    /// - Server and account changes invoke `onChange(false)` so the store adopts cloud state.
    /// - Quota violations and changes to unrelated keys are ignored.
    func startObserving(_ onChange: @escaping @MainActor (_ isInitialSync: Bool) -> Void) {
        if let observer {
            notificationCenter.removeObserver(observer)
        }

        let watchedKey = key
        observer = notificationCenter.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: store,
            queue: .main
        ) { notification in
            guard let isInitialSync = Self.changeKind(from: notification, watchedKey: watchedKey)
            else {
                return
            }
            MainActor.assumeIsolated {
                onChange(isInitialSync)
            }
        }
        store.synchronize()
    }

    /// Classify an external KVS notification for `watchedKey`.
    /// - Initial sync containing `watchedKey` returns `true`.
    /// - Server change containing `watchedKey` or any account change returns `false`.
    /// - Quota violations, missing metadata, or other keys return `nil`.
    private nonisolated static func changeKind(
        from notification: Notification,
        watchedKey: String
    ) -> Bool? {
        guard
            let userInfo = notification.userInfo,
            let reason = userInfo[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
        else {
            return nil
        }

        if reason == NSUbiquitousKeyValueStoreAccountChange {
            return false
        }

        let isSyncReason =
            reason == NSUbiquitousKeyValueStoreServerChange
            || reason == NSUbiquitousKeyValueStoreInitialSyncChange
        let changedKeys = userInfo[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
        guard isSyncReason, changedKeys.contains(watchedKey) else {
            return nil
        }
        return reason == NSUbiquitousKeyValueStoreInitialSyncChange
    }
}
