import Foundation

// Run with the standalone swiftc command in docs/apple-watch-running-parity.md.
// The executable has its own defaults domain; restore any prior settings on exit.
let keys = ["watch.goalIsTime", "watch.goalValue"]
let original = keys.map { UserDefaults.standard.object(forKey: $0) }
defer {
    for (key, value) in zip(keys, original) {
        if let value { UserDefaults.standard.set(value, forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
    }
}
for activity in PlainstrideWorkoutActivity.allCases {
    for indoor in [true, false] {
        for (time, value) in [(false, 0.0), (false, 5000.0), (true, 1800.0)] {
            UserDefaults.standard.set(time, forKey: keys[0])
            UserDefaults.standard.set(value, forKey: keys[1])
            let captured = WatchWorkoutPreset.current(activity: activity, isIndoor: indoor)
            UserDefaults.standard.set(!time, forKey: keys[0])
            UserDefaults.standard.set(99.0, forKey: keys[1])
            let restored = try JSONDecoder().decode(WatchWorkoutPreset.self, from: JSONEncoder().encode(captured))
            precondition(restored == captured)
            precondition(restored.activity == activity && restored.isIndoor == indoor)
            precondition(restored.goalIsTime == time && restored.goalValue == value)
        }
    }
}
print("Passed 42 sport/mode/goal snapshot and persistence cases")
