import { afterEach, expect, it, vi } from "vitest";
import Hls from "hls.js";
import { createIptvHls, iptvHlsConfig } from "./iptv-hls-loader";

afterEach(() => vi.unstubAllGlobals());
it("enables real HLS progressive loading despite its custom-loader constructor guard", () => {
  vi.stubGlobal("self", globalThis);
  const guarded = new Hls({ ...iptvHlsConfig(1), enableWorker: false });
  expect(guarded.config.progressive).toBe(false);
  guarded.destroy();
  const hls = createIptvHls({ enableWorker: false }, 1);
  expect(hls.config.progressive).toBe(true);
  expect(hls.config.loader).toBeDefined();
  hls.destroy();
});
