// @vitest-environment node
import { describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

import { oauth1Header, percentEncode } from "./oauth1";

describe("oauth1Header", () => {
  it("reproduces the OAuth Core 1.0 appendix A HMAC-SHA1 signature", () => {
    const header = oauth1Header({
      method: "GET",
      url: "http://photos.example.net/photos?file=vacation.jpg&size=original",
      consumer: { key: "dpf43f3p2l4k3l03", secret: "kd94hf93k423kf44" },
      token: { token: "nnch734d00sl2jdk", secret: "pfkkdhi9sl3r4s00" },
      nonce: "kllo9940pd9333jh",
      timestamp: 1191242096,
    });
    expect(header).toContain('oauth_signature="tR3%2BTy81lMeYAr%2FFid0kMTYa%2FWM%3D"');
    expect(header).toContain('oauth_consumer_key="dpf43f3p2l4k3l03"');
    expect(header).toContain('oauth_token="nnch734d00sl2jdk"');
    expect(header.startsWith("OAuth ")).toBe(true);
  });

  it("signs form body parameters and omits oauth_token for a consumer-only request", () => {
    const withBody = oauth1Header({
      method: "POST",
      url: "https://example.test/x",
      consumer: { key: "k", secret: "s" },
      bodyParams: { mfa_token: "abc" },
      nonce: "n",
      timestamp: 1,
    });
    const without = oauth1Header({
      method: "POST",
      url: "https://example.test/x",
      consumer: { key: "k", secret: "s" },
      nonce: "n",
      timestamp: 1,
    });
    expect(withBody).not.toContain("oauth_token=");
    const sig = (h: string) => /oauth_signature="([^"]+)"/.exec(h)?.[1];
    expect(sig(withBody)).not.toEqual(sig(without));
  });

  it("percent-encodes per RFC 3986", () => {
    expect(percentEncode("a b!*'()~")).toBe("a%20b%21%2A%27%28%29~");
  });
});
