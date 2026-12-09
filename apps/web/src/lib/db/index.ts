import "server-only";

export type { User, Session } from "./auth";
export {
  getUserById,
  getSessionByToken,
  createSession,
  getUserByAppleSub,
  getUserByEmail,
  upsertUserByAppleSub,
} from "./auth";

export type { RecoveryRow, DayOfWeekRecoveryRow } from "./recovery";
export {
  getLatestRecovery,
  getPreviousRecovery,
  getRecoveryTrend,
  getRecoveryTrendSampled,
  getRecoveryRange,
  getRecoveryByDayOfWeek,
  getEarliestRecoveryDate,
} from "./recovery";

export type { CycleRow, HardestDaySince } from "./strain";
export {
  getHardestDaySince,
  getLatestCycle,
  getPreviousCycle,
  getStrainTrend,
  getStrainTrendSampled,
  getStrainRange,
} from "./strain";

export type { SleepRow, NapRow } from "./sleep";
export {
  getLatestSleep,
  getPreviousSleep,
  getSleepTrend,
  getSleepTrendSampled,
  getSleepRange,
  getSleepRangeRaw,
  getFullSleepTrend,
  getNaps,
} from "./sleep";

export type {
  WorkoutRow,
  WorkoutHrSeries,
  WorkoutsRangeResult,
  TodayWorkoutRow,
  TodayStrainAggregate,
  AllTimeStats,
  YoyMetric,
  YearComparison,
  SportBreakdownRow,
  PersonalRecord,
  PersonalRecords,
  MonthlyRollupRow,
  WorkoutPeriod,
  WorkoutPeriodSummary,
} from "./workouts";
export {
  getWorkoutById,
  getWorkoutDetail,
  capWorkoutRows,
  getWorkoutHrSeries,
  getWorkoutSource,
  getWorkoutsRange,
  getWorkoutRowsRange,
  getWorkoutSourceMarkers,
  getTodayWorkouts,
  getTodayStrainAggregate,
  getAllTimeStats,
  getYearComparison,
  getSportBreakdown,
  getPersonalRecords,
  getMonthlyRollup,
  getWorkoutHistoryFloor,
  getSimilarWorkoutCandidates,
  getWorkoutPeriodSummaries,
  getWorkoutSportsInRange,
} from "./workouts";

export type { PRStats, PRValue, PRStreak } from "./prs";
export { getPRStats, getRecordSeries } from "./prs";

export type { JournalRow } from "./journal";
export { getJournalRange } from "./journal";

export type { DailyMovement, StepsRow, StepsSource } from "./steps";
export {
  resolveStepsSource,
  getLatestSteps,
  getPreviousSteps,
  getStepsPair,
  getStepsRange,
  getStepsTrend,
  getDailyMovementRange,
} from "./steps";

export type {
  Intensity,
  PlanExercise,
  PlanDay,
  PlanStructure,
  PlanRecoveryContext,
  WorkoutPlan,
  SaveWorkoutPlanInput,
} from "./plans";
export { getWorkoutPlans, saveWorkoutPlan } from "./plans";

export type { BodyMeasurementRow } from "./body";
export { getBodyMeasurements } from "./body";

export type { DailySummaryRow, InsightRow, Overview, OverviewSnapshot } from "./summary";
export {
  getDailySummary,
  getDailySummaryForDates,
  getLatestInsight,
  saveInsight,
  getLatestWhoopDataTimestamp,
  getOverview,
  getOverviewSnapshot,
  getHealthContext,
} from "./summary";

export type {
  ChatThread,
  ChatThreadSummary,
  ChatThreadContext,
  ChatMessage,
  ChatMessageInsert,
  ChatMessageStatus,
} from "./coach";
export {
  getChatThreads,
  getLatestChatThread,
  getChatThreadById,
  createChatThread,
  setChatThreadTitle,
  deleteChatThread,
  resolveChatThread,
  getChatThreadContext,
  setChatThreadContext,
  getChatThreadMessages,
  getChatThreadConversation,
  addChatMessages,
  clearChatMessages,
  getChatAttachmentForUser,
} from "./coach";

export type { ChatLog, ChatThreadInfo, ProviderTurnFailure, SyncLog, RouteLog } from "./logs";
export {
  addChatLog,
  getChatLogs,
  getChatThreadInfo,
  latestProviderTurnFailure,
  clearChatLogs,
  addSyncLog,
  getSyncLogs,
  getLastSuccessfulSyncAt,
  addRouteLog,
  getRouteLogs,
  KEEPALIVE_SYNC_SOURCE,
} from "./logs";

export type { ClientLogRow, ClientLogSource, ClientLogLevel, ClientLogKind } from "./client-logs";
export { recentClientLogs } from "./client-logs";

export type { SettingLock } from "./settings";
export {
  getSetting,
  setSetting,
  isSettingLockActive,
  acquireSettingLock,
  releaseSettingLock,
} from "./settings";

export type { UserSettings, UserSettingsInput } from "./user_settings";
export {
  UserSettingsUserMissingError,
  getUserSettings,
  upsertUserSettings,
  deleteUserSettings,
  setCoachGoals,
  markOnboarded,
  setTzIfUnset,
} from "./user_settings";

export type { WebhookEventRow, WebhookEventStatus, InsertWebhookEventInput } from "./webhook";
export {
  insertWebhookEvent,
  markWebhookSucceeded,
  markWebhookFailed,
  markWebhookDiscarded,
  bumpWebhookAttempt,
  getWebhookEvent,
  listFailedWebhookEvents,
} from "./webhook";

export type { EnvironmentDayRow, WeatherSource } from "./environment";
export {
  getEnvironmentRange,
  upsertEnvironmentWeather,
  upsertEnvironmentAirQuality,
  markEnvironmentArchiveChecked,
} from "./environment";
