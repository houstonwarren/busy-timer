import Foundation
import Observation

// MARK: - Daily history

/// Completed reps on one local calendar day, kept separate by burpee type.
struct WorkoutDay: Identifiable {
    let date: Date
    let repsByType: [BurpeeType: Int]

    var id: Date { date }

    /// Return zero for a type without a workout: an empty day and 10-count -> 0.
    func completedReps(of type: BurpeeType) -> Int {
        repsByType[type, default: 0]
    }
}

// MARK: - Workout storage

/// Holds workout history and persists it as JSON in Application Support.
/// An optional `HistoryBackup` mirrors every save to iCloud Key-Value Storage
/// so history survives reinstalls and syncs across devices.
@MainActor
@Observable
final class WorkoutStore {
    private(set) var workouts: [Workout] = []

    private let fileURL: URL
    private let backup: HistoryBackup?

    init(fileURL: URL = WorkoutStore.defaultFileURL, backup: HistoryBackup? = nil) {
        self.fileURL = fileURL
        self.backup = backup
        load()
        backup?.startObserving { [weak self] isInitialSync in
            self?.handleExternalChange(isInitialSync: isInitialSync)
        }
    }

    func add(_ workout: Workout) {
        workouts.insert(workout, at: 0)
        save()
    }

    func delete(atOffsets offsets: IndexSet) {
        workouts.remove(atOffsets: offsets)
        save()
    }

    /// Sum earned reps of one type: 6-count 40 + 10-count 20, asking for 6-count -> 40.
    func totalCompletedReps(of type: BurpeeType) -> Int {
        workouts.filter { $0.burpeeType == type }.reduce(0) { $0 + $1.completedReps }
    }

    /// Combine same-day workouts by type, ordered from oldest to newest.
    var dailyHistory: [WorkoutDay] {
        Dictionary(grouping: workouts) { Calendar.current.startOfDay(for: $0.date) }
            .map { date, workouts in
                WorkoutDay(
                    date: date,
                    repsByType: workouts.reduce(into: [:]) { totals, workout in
                        totals[workout.burpeeType, default: 0] += workout.completedReps
                    })
            }
            .sorted { $0.date < $1.date }
    }

    /// Most recent workout of the given type; seeds the next workout's target.
    func lastWorkout(of type: BurpeeType) -> Workout? {
        workouts.first { $0.burpeeType == type }
    }

    // MARK: - Persistence

    nonisolated static var defaultFileURL: URL {
        URL.applicationSupportDirectory.appending(path: "workouts.json")
    }

    /// Load history from local disk and the backup store, reconciling them:
    /// - Backup present: adopt backup workouts and update the local file if needed.
    /// - Only non-empty local file present: keep local workouts and seed the empty backup.
    /// - Neither present: start empty without writing to the backup.
    private func load() {
        let localData = try? Data(contentsOf: fileURL)
        let localWorkouts = localData.flatMap(decode)
        let backupData = backup?.read()
        let backupWorkouts = backupData.flatMap(decode)

        if let backupData, let backupWorkouts {
            workouts = backupWorkouts
            if backupWorkouts != localWorkouts {
                writeLocalFile(backupData)
            }
        } else if let localData, let localWorkouts {
            workouts = localWorkouts
            // Seed an empty cloud store on upgrade so existing on-device history uploads immediately.
            if !localWorkouts.isEmpty {
                backup?.write(localData)
            }
        }
    }

    /// Apply an external change from the backup store.
    /// - Initial sync merges local and remote workouts by ID so neither device loses history.
    /// - Server or account changes adopt the remote snapshot so additions and deletions sync.
    private func handleExternalChange(isInitialSync: Bool) {
        guard let remoteData = backup?.read(), let remoteWorkouts = decode(remoteData) else {
            return
        }

        if isInitialSync {
            applyInitialSync(remoteWorkouts)
            return
        }

        guard remoteWorkouts != workouts else { return }
        workouts = remoteWorkouts
        writeLocalFile(remoteData)
    }

    /// Merge initial cloud history with any workouts recorded locally before sync finished,
    /// persisting locally and writing back to the cloud only when local had unique workouts.
    private func applyInitialSync(_ remoteWorkouts: [Workout]) {
        let merged = Self.mergeWorkouts(workouts, with: remoteWorkouts)
        guard
            merged != workouts || merged != remoteWorkouts,
            let mergedData = encode(merged)
        else {
            return
        }
        workouts = merged
        writeLocalFile(mergedData)
        if merged != remoteWorkouts {
            backup?.write(mergedData)
        }
    }

    /// Combine two workout lists without duplicating IDs, ordered newest first.
    /// Local [B(t2)] + remote [A(t1), B(t2), C(t3)] -> [C(t3), B(t2), A(t1)].
    private static func mergeWorkouts(_ primary: [Workout], with secondary: [Workout]) -> [Workout] {
        var seen = Set(primary.map(\.id))
        var combined = primary
        for workout in secondary where seen.insert(workout.id).inserted {
            combined.append(workout)
        }
        return combined.sorted { $0.date > $1.date }
    }

    private func encode(_ workouts: [Workout]) -> Data? {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try encoder.encode(workouts)
        } catch {
            assertionFailure("Failed to encode workout history: \(error)")
            return nil
        }
    }

    private func decode(_ data: Data) -> [Workout]? {
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode([Workout].self, from: data)
        } catch {
            assertionFailure("Failed to decode workout history: \(error)")
            return nil
        }
    }

    private func writeLocalFile(_ data: Data) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: fileURL, options: .atomic)
        } catch {
            assertionFailure("Failed to save workout history: \(error)")
        }
    }

    private func save() {
        guard let data = encode(workouts) else { return }
        writeLocalFile(data)
        backup?.write(data)
    }
}
