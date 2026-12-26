# ADR 0002: ONVIF discovery, probing, and control integration

## Status

Proposed

## Context

Adding a camera to Aegivue currently requires manually entering the RTSP host,
port, credentials, and vendor-specific stream paths (for example,
`/Streaming/Channels/101`). Operators must look up manufacturer URL conventions
outside Aegivue, and Aegivue cannot inspect camera capabilities, retrieve device
identity, control PTZ optics, or subscribe to camera-side events.

ONVIF (Profile S and Profile T) is the standard control-plane protocol supported
by most IP cameras, but real-world implementations vary widely across vendors
(clock-skew enforcement, WS-UsernameToken vs. HTTP Digest authentication,
Media v1 vs. Media v2 endpoints, and non-strict XML responses). In addition,
Aegivue's stock Docker Compose topology isolates internal services on bridge
networks, which directly affects UDP multicast discovery.

This document defines the architecture, trust boundaries, protocol strategy,
contracts, schema evolution, and phased delivery plan for adding ONVIF to
Aegivue without breaking existing RTSP-only cameras or weakening [ADR 0001](0001-service-boundaries.md).

## Goals and non-goals

### Goals

- Keep RTSP-only camera configuration 100% supported and backward-compatible.
- Preserve [ADR 0001](0001-service-boundaries.md): `aegivue-media` remains the
  only application service that talks to camera networks.
- Make direct ONVIF probing by host/IP work in the stock Docker Compose bridge
  deployment and across routed camera VLANs.
- Support LAN WS-Discovery cleanly while handling Docker bridge multicast
  limitations explicitly.
- Enforce SSRF protections and credential hygiene across all ONVIF operations.
- Deliver value incrementally, starting with stream-profile probing and
  autofill before adding persistence, PTZ, and ONVIF events.

### Non-goals (initial phases)

- Replacing FFmpeg RTSP ingest or MediaMTX live delivery.
- Full ONVIF WSDL coverage across all profiles (such as Profile G edge
  recording sync, Profile A access control, or firmware updates).
- Encrypted-at-rest secret storage (tracked separately as a platform hardening
  workstream).

## Architecture and service boundaries

All camera-facing ONVIF traffic stays inside `crates/media-engine`, exposed to
`apps/api` over the private `aegivue-internal` network just like existing
worker control endpoints.

```mermaid
flowchart LR
    Browser[Browser] -->|HTTP :8080| Web[Flutter + Nginx]
    Web -->|/api/v1/onvif/*| API[Fastify API]

    API -->|validated JSON| DB[(PostgreSQL)]
    API -->|private HTTP /internal/v1/onvif/*| Media[Rust media engine]

    Media -->|SOAP HTTP/HTTPS unicast| Cameras[IP cameras]
    Media -.->|WS-Discovery UDP :3702 optional LAN| Cameras
    Media -->|RTSP pull| Cameras
```

| Component | ONVIF ownership | Does not own |
| --- | --- | --- |
| Rust media engine (`crates/media-engine/src/onvif/`) | SOAP/HTTP(S) ONVIF client, SSRF target guard, WS-UsernameToken + clock skew + HTTP Digest auth, Media v1/v2 profile & RTSP URI resolution, WS-Discovery UDP probe, future PTZ & PullPoint event workers | Public HTTP API, browser UI |
| Fastify API (`apps/api`) | Public `/api/v1/onvif/*` routes, Zod validation, structured error mapping, `MediaClient` timeout handling, persisting optional `onvif_configs` (Phase 3) | Direct HTTP/UDP traffic to cameras |
| PostgreSQL (`database/migrations/`) | Optional persisted ONVIF metadata and profile tokens (Phase 3+) | Transient discovery scans or probe sessions |
| Flutter web (`apps/web/lib/features/cameras/`) | MVVM probe/discovery workflow that populates `CameraFormData` (`host`, `port`, `mainStream`, `subStream`, suggested name); future PTZ controls in Live View | Direct SOAP calls or raw password persistence |

### Flutter web integration boundaries

Following the MVVM rules in [System architecture](overview.md#flutter-web-structure):

- Add ONVIF probe and discovery calls to `CameraRepository` (not directly from
  widgets to `ApiClient`).
- Coordinate async probe/discovery state, cancellation/generation guards, and
  error states in a dedicated feature `ChangeNotifier` ViewModel (or within
  `CameraEditorViewModel` if kept small and focused).
- Keep the probe/discovery panel as extracted widgets under
  `apps/web/lib/features/cameras/presentation/widgets/` that populate the
  existing `CameraFormData` fields while leaving manual RTSP editing fully
  available.

## Docker networking and WS-Discovery

In [docker-compose.yml](../../docker-compose.yml), `aegivue-media` attaches to
three bridge networks: `aegivue-internal`, `aegivue-cameras`, and
`aegivue-stream`. This has two operational consequences:

1. **Direct ONVIF probing (unicast HTTP/HTTPS) works everywhere.**
   `aegivue-media` can reach cameras on the host LAN and across routed VLANs
   over `aegivue-cameras` without changing Compose networking.
2. **WS-Discovery (`239.255.255.250:3702/udp`) does not cross default Docker
   bridge networks.**
   Multicast probes sent from a bridged container will not reach physical LAN
   cameras unless the container shares a Layer-2 interface with the camera
   subnet.

To handle this cleanly without weakening `aegivue-internal` isolation in the
default deployment:

- **Phase 1 prioritizes direct ONVIF probing by host/IP and port**, so every
  deployment gets ONVIF autofill immediately.
- **Phase 2 adds WS-Discovery** with explicit deployment awareness:
  - Document an optional Compose override (for example, attaching
    `aegivue-media` to a `macvlan`/`ipvlan` camera network or running an
    opt-in LAN discovery configuration) rather than switching the stock
    Compose file to `network_mode: host`.
  - When a discovery scan returns zero cameras, the API response includes a
    non-error diagnostic hint (for example, indicating whether multicast
    discovery may be blocked by bridged container networking) so the UI guides
    the operator straight to direct IP probing.

## Protocol and client design

### Lightweight Rust SOAP/XML client

`crates/media-engine/src/onvif/` should use a small, purpose-built SOAP client
built on `reqwest`, `roxmltree` (or `quick-xml`), `sha1`, and `base64` rather
than a large WSDL-generated schema crate:

- Real IP cameras regularly omit required WSDL elements, vary XML namespace
  prefixes, or return slightly malformed attributes that break strict generated
  deserializers.
- Keeping XML builders and parsers scoped to the exact ONVIF operations Aegivue
  uses keeps compile times, binary size, and function Cognitive Complexity
  (<= 15) low.
- Every parser and auth helper can be unit-tested directly against captured
  vendor XML fixtures.

### Authentication and clock-skew handling

Many cameras reject `WS-UsernameToken` digests when the NVR clock differs from
the camera's internal clock by more than a few seconds. Every probe sequence
must handle auth in this order:

1. Call `tds:GetSystemDateAndTime` **without authentication** to compute
   `clock_offset = camera_utc - host_utc`. If the camera does not support or
   returns an invalid timestamp, fall back to `clock_offset = 0`.
2. When credentials are supplied, attach a `WS-Security` `UsernameToken` header
   using `PasswordDigest = Base64(SHA1(nonce_bytes || created_utf8 || password_utf8))`
   with `Created` adjusted by `clock_offset`.
3. If the camera responds with HTTP `401 Unauthorized` and a
   `WWW-Authenticate: Digest ...` challenge, retry the SOAP request with HTTP
   Digest authentication (keeping WS-Security when required by the device).
4. Map persistent `401`/`403` or SOAP `NotAuthorized` faults to an explicit
   `ONVIF_AUTH_FAILED` error rather than a generic failure.

### Service, profile, and RTSP URI resolution

During a probe against `host` and `onvifPort` (default `80`, optional TLS):

1. Query `tds:GetServices` (with `IncludeCapability=false`), falling back to
   `tds:GetCapabilities` if `GetServices` fails, to resolve service XAddrs:
   - Device (`http://www.onvif.org/ver10/device/wsdl`)
   - Media v2 (`http://www.onvif.org/ver20/media/wsdl`, preferred when present
     for H.265/HEVC cameras)
   - Media v1 (`http://www.onvif.org/ver10/media/wsdl`, fallback)
   - PTZ (`http://www.onvif.org/ver20/ptz/wsdl`, capability detection)
   - Events (`http://www.onvif.org/ver10/events/wsdl`, capability detection)
2. Call `tds:GetDeviceInformation` to collect manufacturer, model, firmware
   version, serial number, and hardware ID.
3. Call `GetProfiles` (Media v2 first, then Media v1 fallback) and extract per
   profile: token, name, video codec (`H264`, `H265`, `MJPEG`, etc.), width,
   height, FPS limit, bitrate limit, and whether audio is present.
4. For each candidate video profile, call `GetStreamUri` requesting unicast
   RTSP over TCP.
5. Normalize each returned RTSP URI for Aegivue's `cameras` model:
   - Parse `host`, `port` (default `554`), and `path` including any query
     string (for example, `/cam/realmonitor?channel=1&subtype=0`). Aegivue's
     `CameraConfig::rtsp_url_for_stream` preserves query strings verbatim on
     `main_stream` and `sub_stream`.
   - **Strip any embedded `userinfo@`** from the returned URI before it leaves
     `aegivue-media`.
   - Note that `cameras` currently stores one RTSP `host` and `port` per
     camera. Each profile response includes its parsed `rtspHost`, `rtspPort`,
     and `rtspPath` so the UI/API can warn if a selected `subStream` advertises
     a different RTSP host or port than `mainStream`.
6. Compute recommended defaults:
   - `recommendedMainProfileToken`: highest-resolution H.264 or H.265 profile
     (compatible with FFmpeg stream-copy MP4 recording).
   - `recommendedSubProfileToken`: lower-resolution **H.264-preferred** profile
     (best compatibility for browser WebRTC/LL-HLS live view and lower-cost
     motion analysis).

## Security and trust boundaries

Because `aegivue-media` also has network access to `aegivue-internal`
(PostgreSQL, Fastify API) and `aegivue-stream` (MediaMTX), accepting
user-supplied probe targets introduces an SSRF surface that must be closed by
design.

### SSRF and resource-abuse controls

All outbound ONVIF HTTP(S) requests in `crates/media-engine` must pass through
a dedicated target guard:

- **Scheme allowlist:** only `http` and `https`.
- **Blocked destinations:**
  - loopback (`127.0.0.0/8`, `::1`),
  - link-local and cloud metadata ranges (`169.254.0.0/16`, `fe80::/10`),
  - unspecified and multicast addresses (`0.0.0.0/8`, `224.0.0.0/4`, `ff00::/8`),
  - internal service hostnames (`localhost`, `aegivue-postgres`, `aegivue-api`,
    `aegivue-webrtc`, `aegivue-media`, `aegivue-web`).
- **DNS pinning:** resolve the target hostname once, validate every resolved IP
  against the guard, and connect to the validated socket address (preventing
  DNS rebinding).
- **Camera-returned XAddr validation:** `GetServices` and `GetCapabilities`
  return URLs supplied by the remote camera. Never trust them blindly:
  - Validate every XAddr through the same SSRF guard.
  - Require the XAddr host to match the originally probed camera IP/host
    (or rewrite private/unroutable camera-advertised IPs back to the probed
    host when the camera sits behind NAT, rather than following an arbitrary
    third-party host).
- **No blind redirects:** disable automatic HTTP redirects on the ONVIF client.
- **Strict bounds:**
  - Connect timeout (e.g., 3s), per-SOAP-call timeout (e.g., 5s), and overall
    probe deadline (e.g., 12s).
  - Hard XML response body cap (e.g., 1 MiB) before parsing.
  - Reject XML DTD declarations (`<!DOCTYPE` / `<!ENTITY`) to prevent entity
    expansion attacks (`roxmltree` rejects external entities and caps expansion
    by default, and an explicit pre-check keeps behavior unambiguous).
  - Bounded concurrency via a Tokio semaphore (e.g., at most 4 concurrent
    probes and 1 concurrent WS-Discovery scan).

### Credential hygiene

- Probe endpoints accept credentials only in `POST` JSON request bodies, never
  in query parameters or URL paths.
- Never log raw passwords, `WS-UsernameToken` headers, `Authorization` headers,
  raw SOAP request XML, or credential-bearing RTSP URIs.
- Never echo credentials back in probe responses.
- When re-probing an already-saved camera (`POST /api/v1/cameras/:id/onvif/probe`),
  `aegivue-media` reads `username` and `password_secret` directly from
  PostgreSQL instead of round-tripping secrets through the API or browser.

## Planned HTTP contracts

### Media engine internal API (`aegivue-media`)

New private endpoints registered alongside [health/mod.rs](../../crates/media-engine/src/health/mod.rs):

- `POST /internal/v1/onvif/probe` — probe an unsaved camera target (`host`,
  optional `port`, optional `use_tls`, optional `service_path`, optional
  `username`, optional `password`).
- `POST /internal/v1/cameras/{id}/onvif/probe` — re-probe a saved camera using
  its stored credentials (with optional port/override fields).
- `POST /internal/v1/onvif/discover` — run a bounded WS-Discovery scan
  (Phase 2, default timeout 3s, capped at 5s).

`MediaClient` in [media-client.ts](../../apps/api/src/clients/media-client.ts)
currently uses a fixed `5_000 ms` `AbortSignal.timeout`. It should be extended
to accept per-request JSON bodies and configurable timeouts (for example,
`15_000 ms` for ONVIF probe/discovery calls while keeping `5_000 ms` for camera
start/stop/status).

### Public Fastify API (`apps/api`)

- `POST /api/v1/onvif/probe`
- `POST /api/v1/cameras/:id/onvif/probe`
- `POST /api/v1/onvif/discover` (Phase 2)

#### Example probe response (Phase 1)

```json
{
  "endpoint": {
    "host": "192.168.30.10",
    "port": 80,
    "useTls": false,
    "servicePath": "/onvif/device_service"
  },
  "device": {
    "manufacturer": "Hikvision",
    "model": "DS-2CD2143G2-I",
    "firmwareVersion": "V5.7.13",
    "serialNumber": "DS-2CD2143G2-I20240101",
    "hardwareId": "88"
  },
  "capabilities": {
    "mediaVersion": "v2",
    "ptz": false,
    "events": true
  },
  "profiles": [
    {
      "token": "Profile_1",
      "name": "mainStream",
      "videoCodec": "H264",
      "width": 2560,
      "height": 1440,
      "fps": 20,
      "hasAudio": true,
      "rtspHost": "192.168.30.10",
      "rtspPort": 554,
      "rtspPath": "/Streaming/Channels/101"
    },
    {
      "token": "Profile_2",
      "name": "subStream",
      "videoCodec": "H264",
      "width": 640,
      "height": 480,
      "fps": 15,
      "hasAudio": false,
      "rtspHost": "192.168.30.10",
      "rtspPort": 554,
      "rtspPath": "/Streaming/Channels/102"
    }
  ],
  "recommendedMainProfileToken": "Profile_1",
  "recommendedSubProfileToken": "Profile_2"
}
```

#### Structured error codes

| Code | HTTP status | Meaning |
| --- | --- | --- |
| `ONVIF_TARGET_BLOCKED` | `400` | Target rejected by SSRF guard or invalid scheme/host |
| `ONVIF_AUTH_FAILED` | `401` or `422` | Camera rejected ONVIF credentials (`422` preferred so browsers/proxies do not mistake camera auth for Aegivue auth) |
| `ONVIF_UNREACHABLE` | `502` | Connection refused, DNS failure, or non-ONVIF HTTP endpoint |
| `ONVIF_TIMEOUT` | `504` | Camera did not respond within the probe budget |
| `ONVIF_UNSUPPORTED` | `422` | Camera responded to ONVIF but returned no usable RTSP profiles |

> [!NOTE]
> Returning `422` with `code: "ONVIF_AUTH_FAILED"` instead of `401` avoids
> colliding with reverse-proxy or future Aegivue user authentication layers.

## Database evolution

- **Phases 1 and 2 require no database migration.** Discovered RTSP host, port,
  `mainStream`, and `subStream` are saved into the existing `cameras` table
  defined in [0001_initial.sql](../../database/migrations/0001_initial.sql).
- **Phase 3 adds a new numbered migration** (for example,
  `database/migrations/0006_camera_onvif.sql`) following the existing 1:1
  satellite table pattern (`recording_configs`, `motion_configs`):

```sql
CREATE TABLE onvif_configs (
  camera_id varchar(64) PRIMARY KEY REFERENCES cameras(id) ON DELETE CASCADE,
  enabled boolean NOT NULL DEFAULT false,
  port integer NOT NULL DEFAULT 80 CHECK (port BETWEEN 1 AND 65535),
  use_tls boolean NOT NULL DEFAULT false,
  service_path text NOT NULL DEFAULT '/onvif/device_service',
  main_profile_token text,
  sub_profile_token text,
  manufacturer text,
  model text,
  firmware_version text,
  capabilities jsonb NOT NULL DEFAULT '{}',
  last_probed_at timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now()
);
```

`camera_views` is updated via `CREATE OR REPLACE VIEW` with a
`LEFT JOIN onvif_configs o ON o.camera_id = c.id` (appending columns at the end
of the view column list, matching the pattern in
[0004_camera_recording_retention.sql](../../database/migrations/0004_camera_recording_retention.sql)),
ensuring zero downtime/compatibility issues for existing RTSP-only rows and
never exposing `cameras.password_secret`.

## Phased delivery plan

### Phase 1: Direct ONVIF probe and stream autofill

- `crates/media-engine`: `src/onvif/` module (SSRF guard, clock-skew +
  WS-UsernameToken + HTTP Digest client, Media v2/v1 `GetProfiles` and
  `GetStreamUri`, URI normalization/credential stripping, internal
  `/internal/v1/onvif/probe` route).
- `apps/api`: configurable timeouts in `MediaClient`, `POST /api/v1/onvif/probe`
  with Zod validation and structured error mapping.
- `apps/web`: "Probe ONVIF" workflow inside the camera settings editor that
  displays discovered device info and stream profiles and autofills `host`,
  `port`, `mainStream`, `subStream`, and optional default name.
- Tests: local mock ONVIF SOAP HTTP server in Rust, Fastify route tests, and
  Flutter ViewModel/widget tests.

### Phase 2: LAN WS-Discovery

- `crates/media-engine`: bounded UDP multicast `Probe`
  (`239.255.255.250:3702`) parsing `ProbeMatches` (`XAddrs`, scopes, hardware
  and device names) with deduplication and diagnostic hints when zero devices
  reply.
- `apps/api`: `POST /api/v1/onvif/discover`.
- `apps/web`: "Scan network" modal/panel that lists discovered cameras and
  hands the chosen device straight into the Phase 1 probe step.
- Docs: optional Docker Compose LAN/macvlan discovery guide under
  `docs/cameras/onvif.md`.

### Phase 3: Persisted ONVIF metadata and re-probing

- New numbered migration `0006_camera_onvif.sql` adding `onvif_configs` and
  updating `camera_views`.
- API create/update support for optional `onvif` configuration plus
  `POST /api/v1/cameras/:id/onvif/probe` using backend-stored credentials.
- Flutter camera settings display of manufacturer/model, ONVIF capabilities,
  and one-click stream re-probe.

### Phase 4: Active ONVIF capabilities (incremental)

Implemented only once Phases 1–3 are validated against real hardware:

- **PTZ control:** `tptz:ContinuousMove`, `tptz:Stop`, `tptz:GetPresets`,
  `tptz:GotoPreset` exposed through `aegivue-media` -> `apps/api` -> Flutter
  Live View controls (only shown when `capabilities.ptz == true`).
- **ONVIF PullPoint events:** supervised per-camera PullPoint subscription task
  in `aegivue-media` (isolated from recording and live publishing) that maps
  camera-side motion/tampering/analytics events into the existing `events`
  table and motion-triggered recording pipeline.

## Verification and testing strategy

CI must not depend on physical cameras:

1. **Rust mock ONVIF SOAP server tests (`crates/media-engine`):**
   - Clock-skew offset calculation via `GetSystemDateAndTime` +
     `WS-UsernameToken` verification.
   - HTTP `401` Digest authentication fallback.
   - Media v2 (`tr2`) preference and Media v1 (`trt`) fallback.
   - Credential stripping from `GetStreamUri` responses and query-string
     preservation.
   - SSRF guard blocking loopback, link-local, internal Compose hostnames,
     malicious `GetServices` XAddr redirects, oversized bodies, DTDs, and
     timeouts.
   - WS-Discovery `ProbeMatches` XML parsing fixtures (Phase 2).
2. **API tests (`apps/api`):**
   - Request schema validation, timeout handling, credential-free error logs,
     and error-code mapping from `MediaClient`.
3. **Flutter tests (`apps/web`):**
   - ViewModel generation/staleness guards, autofill behavior, error display,
     and non-regression of manual RTSP entry.
4. **Real-camera validation (manual/opt-in):**
   - Maintain a vendor compatibility matrix (Hikvision, Dahua, Reolink, Axis,
     TP-Link Tapo, Uniview, Amcrest) documenting tested firmware, Media v1/v2
     behavior, and known quirks before closing each phase.

## Consequences

- `aegivue-media` remains the single network boundary to cameras; `apps/api`
  and `apps/web` never connect directly to cameras.
- Stock Docker Compose deployments get full ONVIF stream probing immediately
  without weakening network isolation.
- LAN WS-Discovery remains opt-in for bridged containers rather than silently
  failing or requiring `network_mode: host` by default.
- Adding a small, focused SOAP layer avoids heavy generated WSDL dependencies
  and handles non-compliant vendor XML gracefully, at the cost of maintaining
  explicit XML helpers for each ONVIF operation we adopt.

## Open decisions before Phase 1 implementation

1. **Default ONVIF port probing:** Should `POST /api/v1/onvif/probe` probe only
   the specified `port` (default `80`) or optionally try a short bounded
   fallback list (for example, `80`, `8000`, `8080`, `8899`) when the user
   omits `port`?
2. **TLS verification for self-signed camera certificates:** Most IP cameras
   with HTTPS enabled use self-signed certificates; decide whether `useTls`
   defaults to strict verification with an explicit opt-in `allowInsecureTls`
   flag per probe.
3. **Phase 4 priority:** Confirm whether PTZ control or ONVIF PullPoint motion
   events should come first after Phase 3.

## Related documentation

- [System architecture](overview.md)
- [ADR 0001: Service boundaries](0001-service-boundaries.md)
- [Adding an RTSP camera](../cameras/rtsp.md)
- [Motion detection and events](../motion/events.md)
- [Configuration reference](../reference/configuration.md)
