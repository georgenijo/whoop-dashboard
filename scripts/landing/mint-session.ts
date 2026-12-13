/**
 * Print a session JWT for the fixture user, signed with the app's own
 * signSessionToken(). The key is the throwaway JWT_SIGNING_KEY that
 * seed-fixture-db.ts generated into <db dir>/fixture.env; nothing real is read.
 *
 * The token authenticates as the `__Host-coach_session` cookie (web) or as
 * `Authorization: Bearer <token>`; no `sessions` row is needed because
 * requireAuth() verifies the JWT signature and then looks up the user.
 *
 *   cd apps/web
 *   set -a; . /tmp/landing-fixture/fixture.env; set +a
 *   node --conditions=react-server --import tsx ../../scripts/landing/mint-session.ts 2
 */
async function main() {
  const userId = Number(process.argv[2]);
  if (!Number.isInteger(userId) || userId <= 0) {
    console.error("usage: mint-session.ts <user id printed by seed-fixture-db.ts>");
    process.exit(2);
  }
  if (!process.env.JWT_SIGNING_KEY) {
    console.error("JWT_SIGNING_KEY is not set; source <db dir>/fixture.env first");
    process.exit(2);
  }
  const { signSessionToken } = await import("@/lib/auth/jwt");
  const { token } = await signSessionToken(userId);
  console.log(token);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
