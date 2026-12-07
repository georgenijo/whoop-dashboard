import { notFound } from "next/navigation";
import { handleLabMcpPost, isLabMcpEnabled } from "@/coach-mcp/lab-http";

export const dynamic = "force-dynamic";

/**
 * LAB ONLY — MCP Streamable-HTTP endpoint for the Coach Lab bridge. Default
 * off: unless `COACH_LAB_MCP=1`, every method defers to Next's normal
 * not-found handling, indistinguishable from an unknown route. Never enable
 * this on the production server.
 */
export async function POST(req: Request): Promise<Response> {
  if (!isLabMcpEnabled()) notFound();
  return handleLabMcpPost(req);
}

function methodNotAllowed(): Response {
  if (!isLabMcpEnabled()) notFound();
  return new Response(null, { status: 405, headers: { Allow: "POST" } });
}

export const GET = methodNotAllowed;
export const HEAD = methodNotAllowed;
export const PUT = methodNotAllowed;
export const PATCH = methodNotAllowed;
export const DELETE = methodNotAllowed;
export const OPTIONS = methodNotAllowed;
