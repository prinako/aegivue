import { execFile } from "node:child_process";
import { createHash } from "node:crypto";
import { stat } from "node:fs/promises";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);

export interface MediaStreamSignature {
  codec_type: string;
  codec_name: string;
  profile?: string;
  level?: number;
  width?: number;
  height?: number;
  pix_fmt?: string;
  sample_rate?: string;
  channels?: number;
  extradata_hash?: string;
  mime_codec_string?: string;
}

export interface MediaSignature {
  streams: MediaStreamSignature[];
}

export interface RecordingStreamProfile {
  codecFingerprint: string;
  mimeType: string;
  videoTrackId: number;
  hasAudio: boolean;
}

const signatureFields: (keyof MediaStreamSignature)[] = [
  "codec_type",
  "codec_name",
  "profile",
  "level",
  "width",
  "height",
  "pix_fmt",
  "sample_rate",
  "channels",
  "extradata_hash",
];

const h264ProfilePrefix: Record<string, string> = {
  Baseline: "4200",
  "Constrained Baseline": "42e0",
  Main: "4d40",
  Extended: "5800",
  High: "6400",
  "High 10": "6e00",
  "High 4:2:2": "7a00",
  "High 4:4:4 Predictive": "f400",
};

const aacProfileCodec: Record<string, string> = {
  Main: "mp4a.40.1",
  LC: "mp4a.40.2",
  "HE-AAC": "mp4a.40.5",
  "HE-AACv2": "mp4a.40.29",
};

function isValidH264Level(level: number | undefined): level is number {
  return (
    typeof level === "number" &&
    Number.isInteger(level) &&
    level > 0 &&
    level <= 255
  );
}

function videoCodecString(stream: MediaStreamSignature): string {
  if (stream.codec_name !== "h264") {
    throw new Error(`Unsupported video codec for MSE: ${stream.codec_name}`);
  }
  if (
    stream.mime_codec_string &&
    /^avc1\.[0-9a-fA-F]{6}$/.test(stream.mime_codec_string)
  ) {
    return stream.mime_codec_string;
  }
  const prefix = stream.profile ? h264ProfilePrefix[stream.profile] : undefined;
  if (!prefix || !isValidH264Level(stream.level)) {
    throw new Error("Unsupported H.264 profile or level for MSE");
  }
  return `avc1.${prefix}${stream.level.toString(16).padStart(2, "0")}`;
}

function audioCodecString(stream: MediaStreamSignature): string {
  if (stream.codec_name !== "aac") {
    throw new Error(`Unsupported audio codec for MSE: ${stream.codec_name}`);
  }
  if (
    stream.mime_codec_string &&
    /^mp4a\.40\.\d+$/.test(stream.mime_codec_string)
  ) {
    return stream.mime_codec_string;
  }
  const codec = stream.profile ? aacProfileCodec[stream.profile] : undefined;
  if (!codec) {
    throw new Error("Unsupported AAC profile for MSE");
  }
  return codec;
}

function streamCodecString(stream: MediaStreamSignature): string {
  if (stream.codec_type === "video") return videoCodecString(stream);
  if (stream.codec_type === "audio") return audioCodecString(stream);
  throw new Error(`Unsupported stream type: ${stream.codec_type}`);
}

export function buildRecordingStreamProfile(
  signature: MediaSignature,
): RecordingStreamProfile {
  const relevant = signature.streams.filter(
    (stream) => stream.codec_type === "video" || stream.codec_type === "audio",
  );
  const video = relevant.find((stream) => stream.codec_type === "video");
  if (!video) {
    throw new Error("Video stream unavailable");
  }
  const audios = relevant.filter((stream) => stream.codec_type === "audio");
  // Match FFmpeg `-map 0:v:0 -map 0:a?` remuxed stream layout.
  const mapped = [video, ...audios];

  for (const stream of mapped) {
    if (!stream.extradata_hash) {
      throw new Error("Decoder configuration unavailable");
    }
  }

  const codecs = mapped.map(streamCodecString);
  const canonical = mapped.map((stream) =>
    Object.fromEntries(
      signatureFields.map((field) => [field, stream[field] ?? null]),
    ),
  );
  const codecFingerprint = createHash("sha256")
    .update(JSON.stringify(canonical))
    .digest("hex");

  return {
    codecFingerprint,
    mimeType: `video/mp4; codecs="${codecs.join(", ")}"`,
    videoTrackId: 1,
    hasAudio: audios.length > 0,
  };
}

const maxCachedProfiles = 512;
const profileCache = new Map<string, RecordingStreamProfile>();

export async function probeRecordingStreamProfile(
  file: string,
): Promise<RecordingStreamProfile> {
  const info = await stat(file);
  if (!info.isFile() || !info.size || !file.endsWith(".mp4")) {
    const error = new Error("Finalized MP4 recording is unavailable");
    error.name = "FileUnavailableError";
    throw error;
  }
  const cacheKey = `${file}:${String(info.mtimeMs)}:${String(info.size)}`;
  const cached = profileCache.get(cacheKey);
  if (cached) return cached;

  const signature = await probeMedia(file);
  const profile = buildRecordingStreamProfile(signature);
  if (profileCache.size >= maxCachedProfiles) {
    const oldest = profileCache.keys().next().value;
    if (oldest !== undefined) profileCache.delete(oldest);
  }
  profileCache.set(cacheKey, profile);
  return profile;
}

/**
 * Use stream configuration, not just codec names: even two H.264 recordings
 * may have incompatible AVC decoder configuration records (SPS/PPS).
 */
export function compatibleMedia(
  previous: MediaSignature,
  next: MediaSignature,
): { compatible: boolean; reason?: string } {
  const relevant = (media: MediaSignature) =>
    media.streams.filter(
      (stream) =>
        stream.codec_type === "video" || stream.codec_type === "audio",
    );
  const a = relevant(previous);
  const b = relevant(next);
  if (a.length === 0 || a.length !== b.length)
    return { compatible: false, reason: "Stream layout differs" };

  const fields: (keyof MediaStreamSignature)[] = [
    "codec_type",
    "codec_name",
    "profile",
    "level",
    "width",
    "height",
    "pix_fmt",
    "sample_rate",
    "channels",
    "extradata_hash",
  ];
  for (let i = 0; i < a.length; i++) {
    const first = a[i];
    const second = b[i];
    if (!first || !second)
      return { compatible: false, reason: "Stream layout differs" };
    // Missing decoder configuration must never be treated as compatible.
    if (!first.extradata_hash || !second.extradata_hash)
      return { compatible: false, reason: "Decoder configuration unavailable" };
    for (const field of fields) {
      if (first[field] !== second[field])
        return {
          compatible: false,
          reason: `Stream ${String(i)}: ${field} differs`,
        };
    }
  }
  return { compatible: true };
}

/** Probe finalized media with a bounded subprocess; no transcoding involved. */
export async function probeMedia(file: string): Promise<MediaSignature> {
  const { stdout } = await execFileAsync(
    "ffprobe",
    [
      "-v",
      "error",
      "-show_streams",
      "-show_data_hash",
      "sha256",
      "-of",
      "json",
      file,
    ],
    { timeout: 10000, maxBuffer: 1024 * 1024 },
  );
  const parsed: unknown = JSON.parse(stdout);
  if (
    !parsed ||
    typeof parsed !== "object" ||
    !("streams" in parsed) ||
    !Array.isArray(parsed.streams)
  )
    throw new Error("Invalid ffprobe output");
  return { streams: parsed.streams as MediaStreamSignature[] };
}
