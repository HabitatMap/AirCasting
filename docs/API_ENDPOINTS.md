# API Endpoints used by mobile apps

**Base URL:** `http://aircasting.org` (configurable via Settings in both apps)

> **Note:** `/users/password.json` is the only endpoint without the `/api/` prefix.
> **Note:** iOS `AirCastingSessionUploadService` hardcodes `http://aircasting.org/api/sessions`, bypassing the configurable base URL.

| Method | Endpoint | Description | iOS | Android |
|--------|----------|-------------|:---:|:-------:|
| DELETE | `/api/fixed/threshold_alerts/{id}` | **Deprecated**, kept for shipped apps; replaced by `PUT /api/v3/{fixed_sessions,stations}/{uuid}/threshold_alerts`. Delete a threshold alert. `above` alerts only: a `below` id answers 401, as for another user's alert | ✓ | ✓ |
| GET | `/api/fixed/active/sessions.json` | Get active fixed sessions in a bounding box | ✓ | ✓ |
| GET | `/api/fixed/sessions/{id}.json` | Get a stream for a specific fixed session | — | ✓ |
| GET | `/api/fixed/sessions/{id}/streams.json` | Get all streams (and measurements) for a fixed session | ✓ | ✓ |
| GET | `/api/fixed/streams/{id}.json` | Get a single stream with measurements | ✓ | — |
| GET | `/api/fixed/threshold_alerts` | **Deprecated**, kept for shipped apps; replaced by `GET /api/v3/{fixed_sessions,stations}/{uuid}/threshold_alerts`. Fetch the user's threshold alerts. `above` only: shipped apps match by `sensor_name` alone and would show a `below` row as the stream's alert. Government station alerts appear with `session_uuid` = the station stream's uuid (the legacy gov session uuid the apps know), not the station's | ✓ | ✓ |
| GET | `/api/realtime/sync_measurements.json` | Fetch new measurements since a timestamp | ✓ | ✓ |
| GET | `/api/sessions/export_by_uuid.json` | Export / share session via email | ✓ | ✓ |
| GET | `/api/user.json` | Sign in (HTTP Basic Auth) | ✓ | ✓ |
| GET | `/api/user/sessions/empty.json` | Download session metadata (without measurements) | ✓ | ✓ |
| GET | `/api/user/sessions/empty.json?stream_measurements=true` | Download full session with measurements | ✓ | ✓ |
| POST | `/api/fixed/threshold_alerts` | **Deprecated**, kept for shipped apps; replaced by `PUT /api/v3/{fixed_sessions,stations}/{uuid}/threshold_alerts`. Create an `above` threshold alert on a **fixed** session's stream, or on a government station's when `session_uuid` is a station stream's uuid (stored as a station alert, visible on v3 too); a mobile or unknown `session_uuid` answers 400 `{session_uuid: ["fixed session not found"]}`. `frequency` is a cooldown in hours (1 or 24) | ✓ | ✓ |
| POST | `/api/realtime/measurements` | Upload fixed measurements (gzip + base64) | ✓ | ✓ |
| POST | `/api/realtime/sessions.json` | Create a new fixed WiFi session | ✓ | ✓ |
| POST | `/api/sessions` | Upload / create a mobile session | ✓ | ✓ |
| POST | `/api/user.json` | Sign up — create new account | ✓ | ✓ |
| POST | `/api/user/delete_account_confirm` | Confirm account deletion with code | ✓ | ✓ |
| POST | `/api/user/delete_account_send_code` | Initiate account deletion (sends email code) | ✓ | ✓ |
| POST | `/api/user/sessions/sync_with_versioning.json` | Sync sessions (get diff of what to upload/download) | ✓ | ✓ |
| POST | `/api/user/sessions/update_session.json` | Update an existing session | — | ✓ |
| POST | `/api/user/settings` | Update user settings | ✓ | ✓ |
| POST | `/users/password.json` | Forgot password — send reset email | ✓ | ✓ |

## Account settings, not yet called by a shipped client

Added for the account-settings screens. v1, same path family as the rest of
`/api/user`; it gets a column above once a build calls it.

**Auth.** `/api/user`, `/api/user/settings`, `/api/user/delete_account_send_code`
and `/api/user/delete_account_confirm` take either `Authorization: Bearer <token>`
— the v3 scheme — or the original HTTP Basic `base64("<token>:X")`. Same
`authentication_token` either way; the bearer form is additive, and every
shipped build keeps working. `/api/user/sessions/*` is a different controller
and stays Basic-only.

| Method | Endpoint | Description |
|--------|----------|-------------|
| PATCH | `/api/user` | Change email, profile name and/or password. Send only the fields being changed — `""` means untouched. A password change requires `current_password` and a matching `password_confirmation`; an email or name change requires neither. The email applies immediately, with no confirmation mail. `authentication_token` is never rewritten or rotated, including on a password change — AirBeams hold it in EEPROM and cannot pick up a new one |

## v3 endpoints, not yet called by a shipped client

The table above lists what the released iOS and Android builds call. The v3
mobile-session API is finished and documented but no shipped client uses it
yet, so it has no column here — it gets rows once a build calls it.

**Time convention for this group.** Every timestamp on the wire is a *real UTC
instant* — epoch milliseconds in JSON, epoch seconds inside the binary upload
frames. Nothing is local time. The session carries `time_zone` (IANA) so a client
can render those instants as the local time the session was recorded in. The
`sessions.*_local` columns behind them hold local wall clock in a naive UTC
column; that is storage, and it stops at the serializer.

This differs deliberately from the web graph endpoints (`/api/v3/fixed_measurements`,
`/api/v3/station_measurements`), which send and return *local-as-UTC* epoch ms so
Highcharts can plot with `useUTC: true`.

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | `/api/v3/app_config` | App setup data: the Help, AirCasting Actions and Learn more link lists, titles translated. No auth |
| POST | `/api/v3/mobile_sessions` | Create a mobile session and its streams |
| GET | `/api/v3/mobile_sessions` | List the caller's mobile sessions — paginated, `{ sessions, meta }`; no notes |
| GET | `/api/v3/mobile_sessions/{uuid}` | One session with stream metadata and notes, no measurements |
| PATCH | `/api/v3/mobile_sessions/{uuid}` | Update title and tags. No PUT; never touches notes, streams or the device |
| DELETE | `/api/v3/mobile_sessions/{uuid}` | Delete a session and record a tombstone. Safe to retry — an already-deleted uuid answers 204, not 404 |
| GET | `/api/v3/mobile_sessions/{uuid}/notes` | The session's notes, ordered by `number` then `id` |
| POST | `/api/v3/mobile_sessions/{uuid}/notes` | Add one note (optional base64 photo); `number` is server-allocated |
| PATCH | `/api/v3/mobile_sessions/{uuid}/notes/{id}` | Edit a note's text and/or photo. No PUT. `photo: null` removes the photo |
| DELETE | `/api/v3/mobile_sessions/{uuid}/notes/{id}` | Delete a note and its photo; remaining numbers keep their gaps |
| GET | `/api/v3/mobile_sessions/{uuid}/measurements` | Measurements for one stream — `sensor_name` required; last 6h by default, or a ≤12h `start_time`/`end_time` window. No point cap |
| POST | `/api/v3/mobile_sessions/{uuid}/finish` | Declare the recording over. Optional `finished_at` (epoch ms, UTC) so a finish queued while offline records the user's instant, not the request's; omit it and the server stamps its own clock. Safe to retry — the first value wins |
| POST | `/api/v3/mobile_sessions/{uuid}/measurements` | Upload binary measurements (25-byte frames, 3000 max per request) |
| GET | `/api/v3/devices` | All the caller's AirBeams (`model` starting `AirBeam`; never the phone microphone), most recently used first, those with no measurements last (`last_used_at` null): `[{mac_address, model, name, last_used_at}]`, `last_used_at` epoch ms UTC of the newest measurement (`sessions.end_time_local` through the session zone). `spec/swagger/v3/devices_spec.rb` |
| PATCH | `/api/v3/devices/{mac_address}` | Rename an AirBeam (the phone microphone answers 404): `{name}` required, ≤64 chars, stripped; `null`/`""` resets to the default `<Model>:<mac>` (its streams' `sensor_package_name`). Mac matched case-insensitively. Session creates register a device on first use with that default and never change it, ignoring any `device.name`. Never touches `sensor_package_name`. 404 `device_not_found` |
| GET | `/api/v3/fixed_sessions` | List the signed-in user's fixed sessions (paginated) |
| POST | `/api/v3/fixed_sessions` | Create a fixed session and its streams |
| GET | `/api/v3/fixed_sessions/{uuid}` | One session, same shape as an `index` row — direct lookup by uuid |
| PATCH | `/api/v3/fixed_sessions/{uuid}` | Update title and tags. No PUT; never touches `is_indoor`, `contribute`, `time_zone`, coordinates, streams or the device |
| DELETE | `/api/v3/fixed_sessions/{uuid}` | Delete a session and record a tombstone. Safe to retry — an already-deleted uuid answers 204, not 404 |
| GET | `/api/v3/fixed_sessions/{uuid}/measurements` | Measurements for one stream — `sensor_name` required; last 6h by default, or a ≤12h `start_time`/`end_time` window. No point cap. No `latitude`/`longitude` (static per-session location) |
| POST | `/api/v3/fixed_sessions/{uuid}/finish` | Decommission a monitor. Takes no body — server time; unlike the mobile route it has no `finished_at` |
| POST | `/api/v3/fixed_sessions/{uuid}/measurements` | Upload binary measurements (9-byte frames, 6000 max per request) |
| GET | `/api/v3/fixed_sessions/{uuid}/threshold_alerts` | The caller's alerts on one fixed session (own, or someone else's public one), one entry per stream: `{sensor_name, above, below}`, each direction `{threshold_value, frequency}` or `null`. No ids |
| PUT | `/api/v3/fixed_sessions/{uuid}/threshold_alerts` | **Full replace** of the caller's alerts on that session — a stream or direction left out is deleted; existing alerts are updated in place, keeping their cooldown. `below` < `above` (`too_large`). 503 `try_again_later` on a concurrent save. `spec/swagger/v3/fixed_session_threshold_alerts_spec.rb` |
| GET | `/api/v3/stations/{uuid}/threshold_alerts` | The caller's alerts on one government station, by `stations.uuid` (as the explore endpoints give it). Same request and response as `/api/v3/fixed_sessions/{uuid}/threshold_alerts`; streams named `Government-<type>`. 404 `station_not_found` for a station the map would not show |
| PUT | `/api/v3/stations/{uuid}/threshold_alerts` | **Full replace** on that station, same rules as the fixed session PUT. `above` alerts also listed on the legacy `/api/fixed/threshold_alerts`, under the station stream's uuid. `spec/swagger/v3/station_threshold_alerts_spec.rb` |
| PUT | `/api/v3/stations/{uuid}/threshold_alerts` | **Full replace** on that station, same rules as the fixed session PUT. Never visible on the legacy `/api/fixed/threshold_alerts`. `spec/swagger/v3/station_threshold_alerts_spec.rb` |
| GET | `/api/v3/favorites` | The caller's favourites in their own order, `{favorites: [...]}`, not paginated. Each item is the explore station detail's fields minus `share_url` and per-stream `update_frequency`/`last_24h`, plus `session_type` (`fixed`/`mobile`), `is_indoor`, `tag_list`, `is_available` and per-stream `average_value`. Fixed AirBeam and government streams carry `last_measurement` (the explore detail's NOW value) and `average_value: null`; mobile streams carry `average_value` (session average) and `last_measurement: null` — the list never reads `measurements`. Every favourite is listed; one the caller could no longer add (a station excluded from the map since) has `is_available: false` — readings kept for a station, withheld for someone else's session — and its details will not open. `spec/swagger/v3/favorites_spec.rb` |
| PUT | `/api/v3/favorites/{uuid}` | Add on top of the list; answers the item. Any own fixed or mobile session, someone else's public outdoor fixed session, a shown government station — `sessions.uuid` or `stations.uuid`. Idempotent: an existing favourite keeps its place. 404 `not_found` for anything else. No limit |
| DELETE | `/api/v3/favorites/{uuid}` | Remove. Idempotent — 204 whether or not it was a favourite; the rest keep their order |
| PUT | `/api/v3/favorites/order` | Reorder: `{uuids: [...]}`, top first; answers the reordered list. A uuid that is not a favourite is ignored; a favourite left out keeps its relative order below the listed ones. 400 on duplicates |
| GET | `/api/v3/explore/map` | Public. Active outdoor AirBeam fixed sessions and EPA stations in a viewport, clustered on the server. `sources` and `measurement_types` are comma-separated, empty = all; whole-number `zoom`. Stations carry title, provider and a `streams` array — one entry per selected stream with `stream_id`, `sensor_name`, `measurement_type`, `unit_symbol` and a `last_measurement` `{value, time}` shaped as on `/api/v3/fixed_sessions`, `value` rounded to an integer; clusters only position and count, plus `value` when one measurement type is selected |
| GET | `/api/v3/explore/stations/{uuid}` | Public. One station in full, behind a marker on `/api/v3/explore/map`, AirBeam session or EPA/EEA station, addressed by `uuid` alone — `sessions.uuid` or `stations.uuid`. A superset of the map's item: adds `device_model` (model only, never the MAC or the owner's device name; null for a station), `is_active`, `time_zone` (IANA zone **of the sensor**, so a client renders the epoch-ms timestamps as local time where the station stands, not where the reader is; non-null for both sources), `share_url` (`/s/<token>` for an AirBeam session, `/g/<token>` for a government station; **absent, not null**, for a station stored before `stations.url_token` existed and not yet backfilled), and per stream `update_frequency` plus `last_24h` `{min, max}` from raw readings. Returns **every** stream, not only the map's filter parameters, and has **no liveness filter** — a favourite that stopped reporting still opens, with `is_active: false` and `last_24h: null`. Private, indoor, excluded and unknown all answer the same 404 |
| GET | `/api/v3/explore/stations/{uuid}/measurements` | Public, no token. The readings behind one stream of a station from `/api/v3/explore/stations/{uuid}`, either source. Required `sensor_name` — one stream per call, spelled as the detail endpoint spells it (`Government-<pollutant>` for a government stream). Optional `start_time`/`end_time`, epoch ms, sent together, at most 12h apart; omitted = the last 6h anchored on the station's last reading, so a quiet station still answers. Returns `[{time, value}]` ascending, `value` unrounded, no `latitude`/`longitude` — both sources stand still. **`time` is a real UTC instant** in epoch ms, the same contract as `/api/v3/fixed_sessions/{uuid}/measurements`; that one converts out of the local-as-UTC `time` column, this one reads `time_with_time_zone` directly, and the two agree except in the repeated hour of a DST fall-back. 404 `not_found` for both "no public station with this uuid" and "station has no such stream"; only the `message` distinguishes them |
| GET | `/api/v3/threshold_sets` | Public. Default colour-scale bands, one entry per measurement parameter (not per AirBeam model); device spellings listed in `aliases`. The same bands the server assigns when a session is created without `thresholds`. Cacheable 1h |

Request and response shapes are in `swagger/swagger.yaml`; the source is
`spec/swagger/v3/mobile_sessions_spec.rb` and `spec/swagger/v3/fixed_sessions_spec.rb`.

### `/api/v3/threshold_sets` — two tables behind one list

Bands live in `threshold_sets` (keyed by `sensor_name` + `unit_symbol`, AirBeam
and the phone mic) and in `stream_configurations` (keyed by `measurement_type` +
`unit_symbol`, government stations). The endpoint merges them so a client never
learns which table owns what. Government bands come from `stream_configurations`
because that is what `StationStreamSerializer` serves for a station's detail
view — reading them elsewhere would let the explore map colour a station
differently from its own detail screen.

Selection is an explicit list of canonical names, never `where(is_default: true)`:
production has nineteen rows carrying that flag, including a second
`AirBeam3-PM10` whose bands are the sound-level ones. `spec/swagger/v3/threshold_sets_spec.rb`
documents the response.

### `/api/v3/app_config` — content lives in a file, not the database

`config/app_config.yml` holds all three link lists and every translation of
their titles. Editing a link, a title or the order is a deploy of that one
file — no migration, no app release. `spec/swagger/v3/app_config_spec.rb`
documents the response.

Language is one exact match, deliberately: `?locale=` is compared against
`supported_locales` in the file (case-insensitively) and anything else — an
unlisted tag, an unlisted region like `pt-BR`, or no parameter — is served as
`en-US`. There is no `Accept-Language` negotiation, no q-values and no
narrowing of a region to its base language. The response echoes `locale` so
the caller can see what it got. A single string with no entry for the asked-for
locale falls back to `en-US`, so no field is ever null for want of a
translation. The list of tags is `supported_locales` in the file — read it
there rather than from a copy here, which drifts. Adding one is not enough on
its own, either: the app's own UI strings ship in the binary, so a new language
still needs a new app build.

For the same reason the client should send the language it has resolved for
its **own** UI, not the device language. The two differ in practice: a Spanish
phone running a build that ships only English strings would otherwise get
Spanish rows inside an English screen.

It must also send the bare language code, not the raw platform identifier.
iOS `Locale.current.identifier` gives `es_MX`, Android `toLanguageTag()` gives
`pt-BR`, and with exact matching both land silently on `en-US` — pass
`languageCode` / the base tag instead.

Three things in the file are easy to get wrong when editing content:

- **`post_slug` on a Learn more card is a cross-property contract**, not a local
  id. It is the HabitatMap post's own URL slug (`page.slug`), and it is the GA4
  join key: HabitatMap reports it as `post_slug`, the outbound link carries it as
  `ac_post`, and the web map's banner already sends the same value from
  `BlogPost.postSlug` in
  `app/javascript/react/components/organisms/Modals/InfoBanner/config.ts`. A
  mobile tap and a web banner tap on the same article must land in the same GA4
  series. Set it by hand and make it match — nothing derives it from the URL,
  because a silently wrong value on a join key is worse than a missing one. See
  `HabitatMap/docs/analytics-tracking.md` §1.3 and §3.3. Help and AirCasting
  Actions rows have no identifier; they are not blog posts.
- **`category` on a card is a key into the `categories` map**, not a label. An
  unknown key is passed through verbatim, so a typo reaches a phone instead of
  raising — `spec/services/app_config/catalog_spec.rb` checks the keys against
  the map instead. A label may be a bare string rather than a locale map when
  it is a product name that does not translate (`actions: AirCasting Actions`).
  The key is `actions`, deliberately not `aircasting_actions`, so it cannot be
  confused with the top-level list of that name.
- **Learn more thumbnails are pre-sized server-side**, via the Netlify Image
  CDN rather than the older `?nf_resize=` transform:
  `/.netlify/images?url=<site-relative path>&w=192&h=192&fit=cover&fm=webp&q=70`.
  That is a 192×192 WebP of a few kB; the same crop through `nf_resize=smartcrop`
  is a ~55 kB PNG, because `nf_resize` cannot emit WebP at all. 192px covers a
  64pt thumbnail at @3x. `fit=cover` crops from the centre — add `&position=top`
  where that cuts the subject. There is no content-aware crop on that endpoint.

## Data access, not called by any AirCasting client

Public reads for external data pipelines. No auth.

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | `/api/v3/sessions` | Sessions by `sensor_package_name`, `tags[]` (any of) and a `start_datetime`/`end_datetime` window on the session's local start, default last 30 days. Not paginated. With `sensor_package_name`, each session lists only that device's streams |

### `/api/v3/sessions` — the device id is a string, not a column

A device is identified only by `streams.sensor_package_name`, `<Model>:<id>`,
stored as the client sent it. The id after the first `:` or `-` matches in
lowercase or uppercase — AirBeam Mini FW 1.0.0 writes it uppercase where older
firmware wrote lowercase — and both variants are sent as exact values so the
lookup stays on `index_streams_on_sensor_package_name`. `:` and `-` stay
distinct: live Bluetooth recordings use `:`, fixed sessions over WiFi and
SD-card syncs use `-`. Phone-microphone streams read plain `Builtin` from every
client (v3 maps the `Builtin` device to it). `spec/swagger/v3/sessions_spec.rb`
documents the response.

## Share links

Not JSON endpoints — each answers a `302` to the web map, opened on one stream.
These are what the `share_url` fields of the session and explore endpoints point
at; follow one, do not rebuild it from the token.

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | `/s/{url_token}` | An AirBeam session. `sessions.url_token` |
| GET | `/g/{url_token}` | A government station. `stations.url_token` |

`sensor_name` is a **required** query parameter on both — the map shows one
stream at a time, so the link has to name which. Use a value the item itself
reported in `streams[].sensor_name`; for a station that is
`Government-<measurement type>`, matched case-insensitively. Missing it is a
`400`; an unknown token, or a stream the item does not have, is a `404`.

A bare token with no query string never reaches either route: the
`query_string: /.+/` constraint misses and the `get '*path'` catch-all serves
the single-page app, a `200` of map HTML that selects nothing.

The two token namespaces are deliberately separate. Both draw from the same
base-36 alphabet over different tables, so the same token can name a session and
a station at once — the path segment is what disambiguates.
`spec/swagger/share_links_spec.rb` documents both.
