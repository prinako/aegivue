import { describe, expect, it } from "vitest";
import {
  buildRecordingStreamProfile,
  compatibleMedia,
  type MediaSignature,
} from "./media-compatibility.js";

const video = {
  codec_type: "video",
  codec_name: "h264",
  profile: "High",
  level: 40,
  width: 1920,
  height: 1080,
  pix_fmt: "yuv420p",
  extradata_hash: "SHA256:abc123",
};

const audio = {
  codec_type: "audio",
  codec_name: "aac",
  profile: "LC",
  sample_rate: "48000",
  channels: 2,
  extradata_hash: "SHA256:audio123",
};

const signature = (streams: MediaSignature["streams"]): MediaSignature => ({
  streams,
});

describe("MSE recording codec compatibility", () => {
  it("accepts identical video and audio decoder configurations", () => {
    expect(
      compatibleMedia(
        signature([video, audio]),
        signature([{ ...video }, { ...audio }]),
      ),
    ).toEqual({
      compatible: true,
    });
  });

  it("rejects different H.264 profiles", () => {
    expect(
      compatibleMedia(
        signature([video]),
        signature([{ ...video, profile: "Baseline" }]),
      ).compatible,
    ).toBe(false);
  });

  it("rejects changed SPS/PPS even when the named codec is identical", () => {
    expect(
      compatibleMedia(
        signature([video]),
        signature([{ ...video, extradata_hash: "SHA256:different" }]),
      ).compatible,
    ).toBe(false);
  });

  it("rejects missing decoder configuration", () => {
    expect(
      compatibleMedia(
        signature([video]),
        signature([{ ...video, extradata_hash: "" }]),
      ).compatible,
    ).toBe(false);
  });

  it("rejects video-only to video-plus-audio transitions", () => {
    expect(
      compatibleMedia(signature([video]), signature([video, audio])).compatible,
    ).toBe(false);
  });

  it("rejects resolution changes", () => {
    expect(
      compatibleMedia(
        signature([video]),
        signature([{ ...video, width: 1280 }]),
      ).compatible,
    ).toBe(false);
  });
});

describe("recording stream profile derivation", () => {
  it("produces deterministic codecFingerprint and fallback RFC 6381 mimeType", () => {
    const first = buildRecordingStreamProfile(signature([video, audio]));
    const second = buildRecordingStreamProfile(
      signature([{ ...video }, { ...audio }]),
    );
    expect(first.codecFingerprint).toMatch(/^[0-9a-f]{64}$/);
    expect(first.codecFingerprint).toBe(second.codecFingerprint);
    expect(first.mimeType).toBe('video/mp4; codecs="avc1.640028, mp4a.40.2"');
    expect(first.videoTrackId).toBe(1);
    expect(first.hasAudio).toBe(true);
  });

  it("prefers ffprobe mime_codec_string when present", () => {
    const profile = buildRecordingStreamProfile(
      signature([
        {
          ...video,
          profile: "Constrained Baseline",
          level: 30,
          mime_codec_string: "avc1.42c01e",
        },
      ]),
    );
    expect(profile.mimeType).toBe('video/mp4; codecs="avc1.42c01e"');
    expect(profile.hasAudio).toBe(false);
  });

  it("changes codecFingerprint when SPS/PPS extradata hash or layout changes", () => {
    const base = buildRecordingStreamProfile(signature([video, audio]));
    const changedExtradata = buildRecordingStreamProfile(
      signature([{ ...video, extradata_hash: "SHA256:other" }, audio]),
    );
    const videoOnly = buildRecordingStreamProfile(signature([video]));
    expect(changedExtradata.codecFingerprint).not.toBe(base.codecFingerprint);
    expect(videoOnly.codecFingerprint).not.toBe(base.codecFingerprint);
  });

  it("fails closed when decoder extradata is missing", () => {
    expect(() =>
      buildRecordingStreamProfile(
        signature([{ ...video, extradata_hash: "" }]),
      ),
    ).toThrow(/Decoder configuration unavailable/);
  });

  it("fails closed when video stream is missing or codec is unsupported", () => {
    expect(() => buildRecordingStreamProfile(signature([audio]))).toThrow(
      /Video stream/,
    );
    expect(() =>
      buildRecordingStreamProfile(
        signature([
          {
            codec_type: "video",
            codec_name: "mpeg4",
            width: 1920,
            height: 1080,
            pix_fmt: "yuv420p",
            extradata_hash: "SHA256:abc123",
          },
        ]),
      ),
    ).toThrow(/Unsupported/);
  });
});
