import Foundation

/// The Plans page's "On your watch" rows: the Garmin workouts Coach scheduled,
/// each with one honest line about how far delivery got. The same words as the
/// web's Plans page (`apps/web/src/lib/plans/scheduled-rows.ts`): a workout is
/// "sent", never "on your watch", because the watch only has it after it syncs.
enum PlansScheduled {
    struct Row: Equatable, Identifiable {
        let id: Int
        /// The stacked day figure: "12" over "Fri".
        let dayNumber: String
        let weekday: String
        let name: String
        let note: String
        /// On its way with nothing wrong: drawn quiet, as something that has not happened yet.
        let pending: Bool
    }

    /// The group's head.
    static let title = "On your watch"

    /// One row per workout, in the order the server sends them (by date).
    /// A row whose date can't be read keeps its place with a blank figure.
    static func rows(_ workouts: [GarminScheduledWorkout], locale: Locale = .current) -> [Row] {
        workouts.map { workout in
            let day = CalendarDay(key: workout.date)
            let (note, pending) = note(workout)
            return Row(id: workout.id, dayNumber: day?.dayNumber(locale) ?? "", weekday: day?.weekdayShort(locale) ?? "",
                       name: workout.name, note: note, pending: pending)
        }
    }

    /// Where the workout is on its way to the watch, and whether that is still
    /// in progress (true) rather than done or stuck (false).
    static func note(_ workout: GarminScheduledWorkout) -> (String, pending: Bool) {
        if workout.sentToDevice, workout.lastError == nil {
            return ("Sent to your watch. It shows up on its next sync.", false)
        }
        // "scheduled" and "sent" both mean Garmin has it on its calendar.
        if workout.deliveryState == "scheduled" || workout.deliveryState == "sent" {
            return workout.lastError == nil
                ? ("On your Garmin calendar. Sent to the watch once it is within a week.", true)
                : ("On your Garmin calendar. Sending it to the watch didn’t work yet; it retries daily.", false)
        }
        return ("Not on your Garmin calendar yet. Ask Coach to try again.", false)
    }
}
