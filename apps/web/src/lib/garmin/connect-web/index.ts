import "server-only";
import type { WorkoutDeliveryAdapter } from "./adapter";
import {
  apiCreateWorkout,
  apiDeleteWorkout,
  apiPrimaryDeviceId,
  apiScheduleWorkout,
  apiSendToDevice,
  apiUnschedule,
} from "./api";
import { getConnectState } from "./tokens";
import { toGarminWorkoutJson } from "./workout-json";

// The ONE module the rest of the app imports to deliver workouts to Garmin.
// It is backed by Garmin Connect's private web API (unofficial, can break, and
// against Garmin's terms: docs/decisions/DECISIONS.md). When the official
// Training API is approved, replace this export with an adapter for it.

export type { WorkoutDeliveryAdapter } from "./adapter";
export { GarminConnectError, type GarminConnectErrorCode } from "./errors";
export { GARMIN_CONNECT_PROVIDER, getConnectState, removeConnectTokens } from "./tokens";
export { clearPendingMfa, hasPendingMfa, startLogin, submitMfaCode, type LoginResult } from "./sso";
export {
  parseStructuredWorkout,
  WorkoutValidationError,
  type StructuredWorkout,
} from "./workout-model";

export type AdapterDeps = { fetchImpl?: typeof fetch; now?: () => number };

export function createGarminConnectWebAdapter(deps: AdapterDeps = {}): WorkoutDeliveryAdapter {
  return {
    state: (userId) => getConnectState(userId),
    async createWorkout(userId, name, workout) {
      return { workoutId: await apiCreateWorkout(userId, toGarminWorkoutJson(name, workout), deps) };
    },
    async scheduleWorkout(userId, workoutId, date) {
      return { scheduleId: await apiScheduleWorkout(userId, workoutId, date, deps) };
    },
    async sendToDevice(userId, workoutId, name) {
      const deviceId = await apiPrimaryDeviceId(userId, deps);
      await apiSendToDevice(userId, workoutId, name, deviceId, deps);
      return { deviceId };
    },
    unscheduleWorkout: (userId, scheduleId) => apiUnschedule(userId, scheduleId, deps),
    deleteWorkout: (userId, workoutId) => apiDeleteWorkout(userId, workoutId, deps),
  };
}

export const garminConnectWebAdapter: WorkoutDeliveryAdapter = createGarminConnectWebAdapter();
