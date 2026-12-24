import { execFileSync, spawnSync } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import Fastify, { type FastifyInstance } from "fastify";
import type { Pool } from "pg";
import { afterEach, describe, expect, it, vi } from "vitest";
import { recordingRoutes } from "../src/modules/recordings/routes.js";

const ffmpegAvailable =
  spawnSync("ffmpeg", ["-version"], { stdio: "ignore" }).status === 0;
const ffprobeAvailable =
  spawnSync("ffprobe", ["-version"], { stdio: "ignore" }).status === 0;

const apps: FastifyInstance[] = [];
const dirs: string[] = [];

afterEach(async () => {
  await Promise.all(apps.splice(0).map((app) => app.close()));
  for (const dir of dirs.splice(0)) {
    rmSync(dir, { recursive: true, force: true });
  }
});

const recordingId = "d01a30dc-9b3f-46de-a11b-5dc06d513f63";

async function buildApp(
  storagePath: string,
  row: { file_path: string; container: string } | null,
) {
  const query = vi.fn(async () => ({ rows: row ? [row] : [] }));
  const app = Fastify();
  app.decorate("db", { query } as unknown as Pool);
  await app.register(recordingRoutes, { storagePath });
  apps.push(app);
  return app;
}

describe("recording fragment profile route", () => {
  it("rejects invalid recording ids", async () => {
    const app = await buildApp("/tmp", null);
    const res = await app.inject({
      method: "GET",
      url: "/not-a-uuid/fragment/profile",
    });
    expect(res.statusCode).toBe(400);
    expect(res.json()).toMatchObject({ code: "VALIDATION_ERROR" });
  });

  it("returns 404 when the recording does not exist", async () => {
    const app = await buildApp("/tmp", null);
    const res = await app.inject({
      method: "GET",
      url: `/${recordingId}/fragment/profile`,
    });
    expect(res.statusCode).toBe(404);
    expect(res.json()).toMatchObject({ code: "NOT_FOUND" });
  });

  describe.skipIf(!ffmpegAvailable || !ffprobeAvailable)(
    "with real FFmpeg MP4 fixtures",
    () => {
      it("returns server-verified profile matching measured fragment videoTrackId", async () => {
        const dir = mkdtempSync(join(tmpdir(), "aegivue-profile-"));
        dirs.push(dir);
        const file = join(dir, "sample.mp4");
        execFileSync(
          "ffmpeg",
          [
            "-y",
            "-hide_banner",
            "-loglevel",
            "error",
            "-nostdin",
            "-f",
            "lavfi",
            "-i",
            "color=c=black:s=160x90:r=10:d=1",
            "-f",
            "lavfi",
            "-i",
            "sine=frequency=440:sample_rate=48000:duration=1",
            "-c:v",
            "libx264",
            "-profile:v",
            "baseline",
            "-level:v",
            "3.0",
            "-pix_fmt",
            "yuv420p",
            "-c:a",
            "aac",
            "-movflags",
            "+faststart",
            file,
          ],
          { timeout: 20000, stdio: "pipe" },
        );

        const app = await buildApp(dir, {
          file_path: "sample.mp4",
          container: "mp4",
        });

        const profileRes = await app.inject({
          method: "GET",
          url: `/${recordingId}/fragment/profile`,
        });
        expect(profileRes.statusCode).toBe(200);
        const profile = profileRes.json<{
          recordingId: string;
          codecFingerprint: string;
          mimeType: string;
          videoTrackId: number;
          hasAudio: boolean;
        }>();
        expect(profile.recordingId).toBe(recordingId);
        expect(profile.codecFingerprint).toMatch(/^[0-9a-f]{64}$/);
        expect(profile.mimeType).toMatch(
          /^video\/mp4; codecs="avc1\.[0-9a-fA-F]{6}, mp4a\.40\.2"$/,
        );
        expect(profile.videoTrackId).toBe(1);
        expect(profile.hasAudio).toBe(true);

        const measuredRes = await app.inject({
          method: "GET",
          url: `/${recordingId}/fragment/measured?startSeconds=0&durationSeconds=1`,
        });
        expect(measuredRes.statusCode).toBe(200);
        const header = measuredRes.headers["x-recording-timing-base64"];
        expect(typeof header).toBe("string");
        const timing = JSON.parse(
          Buffer.from(String(header), "base64url").toString("utf8"),
        ) as { tracks: { trackId: number }[] };
        expect(
          timing.tracks.some((t) => t.trackId === profile.videoTrackId),
        ).toBe(true);
      });

      it("returns 422 for unsupported video codecs", async () => {
        const dir = mkdtempSync(join(tmpdir(), "aegivue-profile-bad-"));
        dirs.push(dir);
        const file = join(dir, "mpeg4.mp4");
        execFileSync(
          "ffmpeg",
          [
            "-y",
            "-hide_banner",
            "-loglevel",
            "error",
            "-nostdin",
            "-f",
            "lavfi",
            "-i",
            "color=c=black:s=160x90:r=10:d=1",
            "-an",
            "-c:v",
            "mpeg4",
            "-movflags",
            "+faststart",
            file,
          ],
          { timeout: 20000, stdio: "pipe" },
        );

        const app = await buildApp(dir, {
          file_path: "mpeg4.mp4",
          container: "mp4",
        });
        const res = await app.inject({
          method: "GET",
          url: `/${recordingId}/fragment/profile`,
        });
        expect(res.statusCode).toBe(422);
        expect(res.json()).toMatchObject({ code: "UNSUPPORTED_MEDIA" });
      });
    },
  );
});
