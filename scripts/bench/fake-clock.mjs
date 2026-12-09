// Bench-only clock shift. Load with NODE_OPTIONS="--import <this file>" and
// COACH_BENCH_CLOCK_OFFSET_MS=<ms> so a local Coach answers "today",
// "tonight" and "just now" as of a database snapshot's moment instead of the
// real wall clock. Every process that inherits NODE_OPTIONS (Next, its
// workers, the Coach MCP server) shares the one offset; time still advances.
//
// The Cursor agent CLI is skipped: it talks to Cursor's servers and should
// keep real time for auth and TLS. Never set this in production.
const offset = Number(process.env.COACH_BENCH_CLOCK_OFFSET_MS ?? "");
const script = process.argv[1] ?? "";
if (Number.isFinite(offset) && offset !== 0 && !/cursor-agent/i.test(script)) {
  const RealDate = Date;
  const shiftedNow = () => RealDate.now() + offset;
  globalThis.Date = new Proxy(RealDate, {
    construct(target, args, newTarget) {
      return Reflect.construct(target, args.length === 0 ? [shiftedNow()] : args, newTarget);
    },
    // `Date()` called as a function returns the current time as a string.
    apply() {
      return new RealDate(shiftedNow()).toString();
    },
    get(target, prop, receiver) {
      if (prop === "now") return shiftedNow;
      return Reflect.get(target, prop, receiver);
    },
  });
}
