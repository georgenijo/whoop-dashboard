import type { StructuredWorkout } from "./workout-model";

/**
 * What the workout-delivery layer (lib/garmin/workout-delivery.ts) needs from a
 * Garmin backend. The unofficial Garmin Connect web adapter (./index.ts)
 * implements it today; the official Garmin Training API, once approved, can
 * replace it with the same interface and nothing else changes. (The official
 * API schedules straight to the device, so its `sendToDevice` can be a no-op.)
 *
 * Every method throws `GarminConnectError` with an honest code; none of them
 * returns a password, token or response body.
 */
export interface WorkoutDeliveryAdapter {
  /** Is there a stored, not-known-dead connection for this user? */
  state(userId: number): "connected" | "needs_reconnect" | "disconnected";

  /** Put the workout in the user's Garmin workout library. */
  createWorkout(userId: number, name: string, workout: StructuredWorkout): Promise<{ workoutId: string }>;

  /** Put a library workout on the user's calendar for `date` (YYYY-MM-DD). */
  scheduleWorkout(userId: number, workoutId: string, date: string): Promise<{ scheduleId: string }>;

  /**
   * Ask Garmin to push the workout to the user's primary device now. Resolves
   * when Garmin accepted the request, NOT when the watch has it: the watch
   * downloads on its next sync with the phone or Wi-Fi.
   */
  sendToDevice(userId: number, workoutId: string, name: string): Promise<{ deviceId: string }>;

  /** Remove a calendar entry. A missing entry is not an error. */
  unscheduleWorkout(userId: number, scheduleId: string): Promise<void>;

  /** Delete a library workout. A missing workout is not an error. */
  deleteWorkout(userId: number, workoutId: string): Promise<void>;
}
