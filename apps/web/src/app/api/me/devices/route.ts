import { NextResponse } from "next/server";
import { requireAuth } from "@/lib/auth";
import { getConnectedDevices, setMainDevice } from "@/lib/db/connected-devices";
import { isFeatureEnabled } from "@/lib/feature-flags";

export const dynamic = "force-dynamic";

// GET /api/me/devices: the signed-in user's devices and which one is main.
// PUT /api/me/devices { main_device }: choose the main device.
//
// Off unless MULTI_DEVICE=1 (or an admin override): both verbs 404 before any
// auth or DB work. One authenticated route serves web and iOS (requireAuth
// takes the session cookie or the iOS bearer token), so there is no
// /api/ios twin. The only user id used is requireAuth's.

const notFound = () => NextResponse.json({ error: "not_found" }, { status: 404 });

export async function GET(req: Request) {
  if (!isFeatureEnabled("MULTI_DEVICE")) return notFound();
  try {
    const { user } = await requireAuth(req);
    return NextResponse.json(getConnectedDevices(user.id));
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}

export async function PUT(req: Request) {
  if (!isFeatureEnabled("MULTI_DEVICE")) return notFound();
  try {
    const { user } = await requireAuth(req);
    let body: { main_device?: unknown } | null;
    try {
      body = (await req.json()) as { main_device?: unknown } | null;
    } catch {
      return NextResponse.json({ error: "invalid_json" }, { status: 400 });
    }
    if (!body || typeof body !== "object") {
      return NextResponse.json({ error: "invalid_json" }, { status: 400 });
    }
    const result = setMainDevice(user.id, body.main_device);
    if (!result.ok) {
      return NextResponse.json(
        { error: result.reason },
        { status: result.reason === "not_connected" ? 409 : 400 },
      );
    }
    return NextResponse.json(result.devices);
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
