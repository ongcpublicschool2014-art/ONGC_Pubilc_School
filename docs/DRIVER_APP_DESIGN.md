# FIT Transport Crew: design (master prompt, step 1)

The Android app for bus drivers, attenders and conductors. This is the first reply the master prompt asks for: folder structure, Drift tables, sync engine, screens and routes, and the database changes. Nothing is built until you say **go**.

## 1. Decisions

| # | Question | Decision |
|---|---|---|
| 1 | Backend | **Supabase**, like the desktop and parent apps. The app calls `public.tr_crew_*` database functions (SECURITY DEFINER). Two Edge Functions: `crew-otp` (SMS OTP) and `crew-upload` (signed photo upload). No direct table access. |
| 2 | Login and session | A **crew session** in its own table `public.tr_crew_session` (30 days, token stored hashed as for parents). Not in `app_session`: that table feeds `session_context()` and the row-security hook, which give a session with a school and no parent the whole school's data. The `tr_crew_*` functions check the crew token themselves and are listed in the request gate (`app_gate.rpc_open`). Login with mobile + password, or mobile + OTP. Passwords in a new `public.tr_staff_login`. Each phone is registered in `tr_app_device`; revoking it ends its sessions. |
| 3 | `staf_id` | **Kept.** 002's rename to `employee_id` is dropped (the live API uses `staf_id` 27 times, with a key to `ongc<year>.staffmast`). |
| 4 | Extra riders | `tr_trip_student` gets a surrogate key (`trip_student_id`) and `rider_type` (ENROLLED, OTHER_VEHICLE, NON_ENROLLED). `is_extra` stays and is kept equal to `rider_type <> 'ENROLLED'`. Enrolled riders stay unique per trip, and a student is on a trip once. As built (P3): staff riders keep their key (the app adds students only, as the master prompt asks), and get the mark's time and crew member. |
| 5 | Alternate vehicle | `tr_vehicle_change_request` (driver asks, admin approves). Approved requests apply when trips are made (`original_vehicle_id` keeps the usual bus). Daily Trips stays the same-day override. |
| 6 | Desktop approvals | New desktop screen **Transport → Crew Requests**: leave, expenses, fuel and service checks, vehicle changes. Plus: app password and devices on Transport Staff, tracking mode on Vehicles, app rules and checklist items in Transport Setup, a reason code on Daily Trips' Cancel. |
| 7 | Where the app lives | New Flutter project `E:\Github\fit_transport_crew`, its own git repo. A private GitHub repo is created only when you say so. |
| 8 | Name and package | **FIT Transport Crew**, `in.fitschool.crew` (cannot change after the first Play Store release). |
| 9 | Notifications | As in the parent app: **no Firebase**. Local notifications through `awesome_notifications`; decisions (leave approved, expense rejected, a changed vehicle) arrive with each sync and are shown as a notification. Firebase push can be added later without changing the rest. |
| 10 | Languages | English and Tamil. |
| 11 | Android builds | Android command-line SDK and Java 17 in `E:\Android` (no Android Studio; installed and working). Tested on a real phone over USB. Release APKs also built by GitHub Actions. |
| 12 | Live database | `transport_33_driver_app.sql` goes to live only after the full transport test suite passes. |
| 13 | Distribution | As in the parent app: a direct APK with in-app update from the `app-updates` bucket (`latest-crew-android.json`), and the same `maintenance.json` gate. No Play Store needed. |
| 14 | Supabase project | Compiled-in default plus an override file, like the desktop app. Development uses `esgguehqlymultdyccae` (it has the transport module). **Open:** the parent app and the installer use `xjdvrrcmvyjocxynmhql`; which project the released crew app uses is yours to decide (section 11). |

## 2. Why 002 is not run as written

- The live database has no `transport` schema: masters are in `public`, each year's tables in `transport<yyyy><yyyy>`, the code in `transport_core`. 002 fails on its first statement.
- It would rename `staf_id`, replace the trip generator (the 9 PM run, rider sync, Replace Trip and Day-wise Exceptions depend on the current one), and require a reason code that Daily Trips' Cancel does not send.
- `RETURNED_TO_SCHOOL` (18 letters) does not fit `tr_trip_student.status varchar(16)`.

Its content is kept, rewritten as `migrations/desktop/transport_33_driver_app.sql` (section 7).

## 3. Following the parent app

The parent app is `ONGC_Pubilc_School_mobileapp` (cloned to `E:\Github\ONGC_Pubilc_School_mobileapp`). The crew app follows it, and differs only where the master prompt needs something the parent app does not have.

| Topic | Parent app | Crew app |
|---|---|---|
| Folders | Layer-first: `config`, `core/{constants,services,utils}`, `data/models`, `presentation/{providers,screens,widgets}` | **Same**, with `data/local` (Drift) and `data/repositories` added. Replaces the master prompt's feature-first folders. |
| State | Riverpod 2, hand-written providers | **Same** (no code generation) |
| Server | `supabase_flutter`, `SupabaseService`, `AppTokenHttpClient` adds `x-app-token`; RPCs | **Same** (no Dio, no REST layer) |
| Routing | go_router, `ShellRoute` + `MainScaffold`, redirect on session | **Same** |
| Look | Peacock colours (ink `#17232B`, paper `#F5F1E8`, teal `#0F6B63`, marigold `#F0A43A`), Plus Jakarta Sans, light only, text scale 0.85–1.3 | **Same** colours and font; larger controls (56 px), as drivers use it one-handed |
| Maintenance and update | `maintenance.json` gate; APK update from `app-updates/latest-android.json` | **Same**, with its own `latest-crew-android.json` |
| Notifications | `awesome_notifications`, local only | **Same** |
| OTP | Edge Function `parent-otp`, `pinput` | **Same** pattern: Edge Function `crew-otp`, `pinput` |
| Session token | SharedPreferences | **Secure storage** (the master prompt's rule; drivers' phones may be shared) |
| Offline | Online only | **Drift + outbox** (buses lose signal; the master prompt requires it) |
| Package id | `com.example.school_fees_app` (the template's placeholder, never changed) | `in.fitschool.crew` |

## 3a. Folder structure

```
fit_transport_crew/
  android/                      in.fitschool.crew; location + foreground-service permissions
  lib/
    main.dart, app.dart         as the parent app: Supabase with AppTokenHttpClient, MaintenanceGate, text-scale clamp
    config/       routes.dart (go_router + ShellRoute), theme.dart (Peacock), supabase_config.dart (default + override file)
    core/
      constants/  app_colors, app_sizes, app_strings, app_text_styles (from the parent app; bigger tap sizes)
      services/   supabase_service.dart (client + session token), app_token_http_client.dart, maintenance_service.dart,
                  update_service.dart, apk_installer*.dart, notification_service.dart (all from the parent app),
                  session_store.dart (secure storage), app_lock.dart (PIN / fingerprint),
                  sync_service.dart (outbox engine, workmanager), photo_service.dart (<= 200 KB, upload), gps_service.dart
      utils/      formatters, validators, server_time (from the parent app), ids.dart (UUID v4), api_error.dart (CODE: message)
      enums/      transport_enums.g.dart (generated, see section 6)
      l10n/       app_en.arb, app_ta.arb
    data/
      models/     trip, trip_stop, rider, checklist, expense, fuel_log, service, leave, vehicle_change, crew_member
      local/      app_database.dart (Drift), tables/, daos/
      repositories/ one per area: reads the server, keeps the local copy, writes through the outbox
    presentation/
      providers/  auth_provider (crew version of the parent's), trip_provider, attendance_provider, sync_provider, records providers
      screens/    auth/ home/ trip/ attendance/ expenses/ fuel/ service/ leave/ vehicle_change/ records/ settings/
      widgets/    common/ (from the parent app where they fit), trip/, attendance/
  tool/gen_enums.dart
  test/                         unit (repositories, sync engine, validators) and widget tests
  integration_test/offline_drop_trip_test.dart
  .github/workflows/android.yml signed APK on a version tag
```

## 4. Drift tables (on the phone)

| Table | Holds |
|---|---|
| `me` | The signed-in crew member, school, today's settings (rules from `tr_settings`). The token itself is in secure storage, not here. |
| `trips` | Today's trips (and history pages): route, way, vehicle, `original_vehicle_id`, tracking mode, planned/actual times, odometers, status, my roles on it. |
| `trip_stops` | Stops per trip in `visit_seq` order, planned and actual arrival, status. |
| `trip_crew` | Crew per trip, role, check-in time. |
| `trip_riders` | Students and staff riders (`kind`), stop, drop stop, `rider_type`, status, boarded / alighted times, mark method, handover name and relation, `marked_client_at`, `client_uuid`, sync state. |
| `checklist_items` | The school's pre- and post-trip items. |
| `trip_checklist` | Answers per trip and item, photo, sync state. |
| `trip_events` | SOS, breakdown, other events, with position and photo. |
| `expenses`, `fuel_logs`, `services`, `leaves`, `vehicle_changes` | The crew member's own records: local copy keyed by `client_uuid`, server id once synced, the status the office set. |
| `photos` | Compressed photo on the phone, what it belongs to, upload state, stored path. |
| `gps_pings` | Positions waiting to be sent (MOBILE_GPS vehicles only). |
| `outbox` | Every write waiting for the server: order, operation, payload, photos it needs, state, attempts, next try, last error. |
| `vehicles` | Vehicles for the alternate-vehicle request. |

## 5. Sync engine

1. **Every action is local first.** One Drift transaction writes the record (state *pending*) and an outbox row with a new UUID v4 `client_uuid` and the phone's time (`*_client_at`). The screen updates at once.
2. **Order.** The outbox is sent in the order written, so a trip's start goes before its attendance and its end. A row that needs photos waits until they are uploaded; the stored path is then put in the payload.
3. **Idempotent server.** Each `tr_crew_*` call takes `client_uuid`. A repeat returns the first result, so a retry never doubles an expense or a rider. Attendance marks keep the newest `marked_client_at`, so an old offline mark cannot overwrite a newer one.
4. **When it runs.** While the app is open (every 30 s when something waits), when the network comes back, and through workmanager (every 15 minutes, the Android minimum, plus once right after a write).
5. **Errors.**
   - A network or server fault is retried after 30 s, 1, 2, 4 … up to 30 minutes.
   - A rule the server refuses (for example `ODOMETER_BELOW_LAST`) marks the item *failed*, with the server's message on it. It can then be corrected and sent again, or discarded.
   - `SESSION_REVOKED` signs the user out and clears the phone's data.
6. **Reading.** Today's trips are fetched on opening, on pull-to-refresh and after each sync. What the office decides (approvals, verify status, a changed vehicle) comes from the server; local pending changes show on top until they are synced.
7. **Shown to the user.** A badge on each item (waiting, sent, failed) and "N items waiting" on the home screen.
8. **GPS positions** go in their own buffer, sent in batches of up to 50 every ping interval while online. They are kept for at most 7 days (the server refuses older ones).

## 6. Status values as Dart enums

`tool/gen_enums.dart` calls `tr_crew_enums()`, which returns the CHECK lists from the database (trip status, reason codes, rider types, expense types, leave types and so on). It writes `transport_enums.g.dart`, which is committed. Run it again after a database change, and a test fails if an enum and the database disagree.

## 7. Database changes: `transport_33_driver_app.sql`

Built in steps: **`transport_33_driver_app.sql`** (P1: sessions, phones, passwords, OTP, `tr_crew_trips`), **`transport_35_crew_trip_flow.sql`** (P2: the app rules, `tr_checklist_item`, the trip's odometer, photos and reason code, `tr_trip_checklist`, `tr_trip_expense`, events from the app, the close check, `tr_crew_write` for each write once) , **`transport_36_crew_riders.sql`** (P3: the riders' key, type, reason, handover, RETURNED_TO_SCHOOL and mark times; the stop's arrival source; attendance, stop arrival, extra riders and the rider search; the trips sent with their riders) and **`transport_37_crew_requests.sql`** (P4: leave, fuel, service lifecycle, alternate vehicle requests, the crew member's records, the desktop's Crew Requests; `transport_38` its menu) and **`transport_39_crew_tracking.sql`** (P5: the vehicle's tracking mode, the phone's positions `tr_crew_gps_pings`, stops reached and left by GPS, parents told from the marks).

As built in P5: the phone follows the bus only on a trip of a MOBILE_GPS bus that is running and that this crew member drives (the driver's phone), through geolocator's own Android foreground service and its notification (no flutter_foreground_task: one plugin less, the same effect); positions are kept in Drift and sent in batches of 50, after the trip's start has been sent. Battery level comes from a small call of the app's own (MainActivity), as battery_plus does not resolve with this Flutter. The phone becomes a GPS device (`tr_gps_device` MOBILE_APP, IMEI `APP<app_device_id>`) on its first position; a position is kept once (the same phone and time). A stop is reached within its radius (the stop's own, else Transport Setup's) and left beyond it, between the trip's start and end; the trackers' positions (`gps_ingest`) mark the stops too. The trip takes its vehicle's mode at read time (no `tr_trip.tracking_mode` copy). "Arrived" shows only on a bus nobody follows (NONE); when the column was made, a vehicle with a tracker mapped became HARDWARE_GPS, the others NONE. Parents are told in the parent app (the school app's `notification` table, which the parent app shows and listens to) when Transport Setup's `manual_mode_notifications` is on: BOARDED, DROPPED, REACHED_SCHOOL and NOT_BOARDED, from a mark of the crew or the office on today's trips, once per child, alert and the day's pickup or drop; a day exception the parents told the school sends nothing. The text is the PUSH template of Notification Templates, else a built-in one; `tr_notification_log` keeps what was sent. The office's decisions reach the crew as local notifications (awesome_notifications) with the next fetch: while the app is open every 10 minutes and when it comes back, and from the background task every 15 minutes. Tamil: every text, chosen in Settings and kept with the phone. The in-app update reads `app-updates/latest-crew-android.json` of the project the app talks to (`tool/publish_release.ps1` writes it with the APK).

As built in P4: records the office enters itself (the Vehicles screen's Fuel and Service tabs, leave entered by hand) are verified / approved as they are made; only the crew's wait for the office. A problem only REPORTED leaves the bus on the road; it is UNDER_REPAIR while IN_WORKSHOP. Fuel readings do not update the vehicle's odometer (a typo there would block the next trip's start); trip end readings do. Approving an alternate vehicle changes the trips already made through Daily Trips' own checks, so the approver needs Daily Trips too. "My month" needs signal the first time; the phone keeps each month it showed.

As built in P3: the extra rider's approval (`extra_rider_needs_approval`, `approval_status`) waits for P4's Crew Requests screen, where the office would approve it; the home route and vehicle of an OTHER_VEHICLE rider are not stored (their enrollment says them). The "Arrived" buttons show on every bus for now: the GPS ingestion does not detect stops yet, so no bus would otherwise record its arrivals. With P5's tracking mode, a bus whose GPS marks the stops loses them.

**`public` (shared by every year)**

| Table | Change |
|---|---|
| `tr_settings` | 002's app rules: other-vehicle and non-enrolled riders allowed, extra rider needs approval, odometer photo required, max km per trip, odometer tolerance, how early a trip may start, pre-trip checklist required, child check on close, notifications in manual mode, expense auto-approve limit, transport in-charge mobile. |
| `tr_vehicle` | `tracking_mode` HARDWARE_GPS, MOBILE_GPS or NONE (set to HARDWARE_GPS where a tracker is fitted). |
| `tr_vehicle_service` | Lifecycle (REPORTED, IN_WORKSHOP, COMPLETED, CANCELLED), expected ready date, completed on, bill, reported by, verify status, `client_uuid`. An open service puts the vehicle UNDER_REPAIR; closing the last one makes it ACTIVE. |
| `tr_checklist_item` | New: the school's pre- and post-trip items. |
| `tr_app_device` | New: each crew phone (platform, model, app version, push token, as GPS tracker for MOBILE_GPS), active or revoked. |
| `tr_staff_login` | New: crew password (bcrypt), wrong tries, locked until, must-change flag. |
| `tr_crew_otp` | New: crew login OTPs (hash only, expiry, tries, send limits), as `parent_otp`. |
| `tr_crew_session` | New: crew sessions (token hash, staff, phone, how they signed in, 30-day expiry, revoked and why). Kept apart from `app_session`. |
| `app_gate` | The `tr_crew_*` functions added to `rpc_open` (they check the crew token themselves). |

**Every year schema (`transport20262027` and the years after it)**

| Table | Change |
|---|---|
| `tr_trip` | Tracking mode, `original_vehicle_id`, odometer photos, started / ended by, `status_reason_code` (required for CANCELLED and ABORTED from now on; Daily Trips' Cancel gets a reason list), status changed at / by, phone times, `running_km` (end minus start), end ≥ start. A trigger refuses a start below the vehicle's last reading minus the tolerance, and a trip longer than the max km, and updates the vehicle's odometer. |
| `tr_trip_stop` | `arrival_source` (GPS or MANUAL), marked by. |
| `tr_trip_staff` | Check-in position and selfie. |
| `tr_trip_student` | Key `trip_student_id`; enrollment optional (NON_ENROLLED); `rider_type`, home route and vehicle, drop stop, extra reason and remarks, approval, handover name and relation, `marked_client_at`, `client_uuid`. Status widened to 20 with RETURNED_TO_SCHOOL. `is_extra` kept in step. |
| `tr_trip_staff_rider` | The same for staff riders (`staf_id` kept); status adds ON_LEAVE. |
| `tr_staff_leave` | Leave type, half day, applied by, decided by / at / remarks, `client_uuid`; status APPLIED, APPROVED, REJECTED, CANCELLED (the app applies; the desktop decides). |
| `tr_fuel_log` | Trip, station, payment mode, full tank, bill and meter photos, verify status, `client_uuid`. |
| `tr_trip_event` | Raised by, photo, `client_uuid`. |
| `tr_trip_expense` | New: toll, parking, puncture … with bill photo and approval. |
| `tr_vehicle_change_request` | New: alternate vehicle request and decision. |
| `tr_trip_checklist` | New: checklist answers per trip. |

**`transport_core` and functions**

- `fn_generate_trips`: also applies approved vehicle change requests and copies the vehicle's tracking mode. The current 9 PM run, rider sync, Replace Trip and Day-wise Exceptions are kept as they are.
- New: `fn_trip_close_check`, `fn_mark_stop_arrival`, the odometer and service triggers, the crew session check (`crew_ctx`), and `public.tr_crew_*` (section 9).
- Storage: bucket `transport-crew`, paths `<school>/<yyyy-mm>/<kind>/<photo uuid>.jpg` (kind: odometer, bill, checklist, event). Read like the desktop's transport files (public, under a random name the office's screens can open); written only through `crew-upload`'s signed upload URLs after the crew token is checked. A record takes only a link of its own school's folder.
- Tests: a new section in `transport_02_phase1_tests.sql` for every rule above.

## 8. Screens and routes (go_router)

| Route | Screen |
|---|---|
| `/login` | Mobile + password |
| `/login/otp` | Mobile + OTP |
| `/lock` | PIN or fingerprint to reopen |
| `/home` | Today's trips, alternate-vehicle banner, SOS while a trip runs, "N items waiting" |
| `/trip/:id` | Trip overview; driver and/or attender actions by my role on this trip |
| `/trip/:id/check-in` | Crew check-in |
| `/trip/:id/checklist/:phase` | Pre-trip or post-trip checklist |
| `/trip/:id/start` | Start odometer + meter photo |
| `/trip/:id/roster` | Attendance by stop (tabs Students and Staff); "Arrived" buttons when the vehicle has no GPS |
| `/trip/:id/roster/extra` | Add an other-vehicle or non-enrolled rider |
| `/trip/:id/status` | Cancel or abort with reason |
| `/trip/:id/expense` | New expense |
| `/trip/:id/end` | Close check (names who is still on board), end odometer + photo, running km |
| `/leave`, `/leave/new` | My leave; apply |
| `/fuel`, `/fuel/new` | Fuel log |
| `/service`, `/service/new`, `/service/:id` | Report a problem, record a service |
| `/vehicle-change`, `/vehicle-change/new` | Alternate vehicle requests |
| `/me` | My trips, km per month, expenses, document expiry |
| `/settings` | Language, PIN / fingerprint, waiting items, sign out |
| `/sync` | Waiting and failed items |

SOS is a sheet over any trip screen, not a route.

## 9. API: the master prompt's contract as Supabase calls

| Contract | Call |
|---|---|
| auth/login, auth/otp/request, auth/otp/verify, auth/refresh, auth/logout, GET me | `tr_crew_login`, Edge Function `crew-otp`, `tr_crew_login_otp`, `tr_crew_refresh`, `tr_crew_logout`, `tr_crew_me` |
| GET trips/today | `tr_crew_trips(token, date)` |
| check-in, checklist, start, status, close-check, end | `tr_crew_check_in`, `tr_crew_checklist_save`, `tr_crew_trip_start`, `tr_crew_trip_status`, `tr_crew_close_check`, `tr_crew_trip_end` |
| stops/{id}/arrive, attendance, students/search, extra-riders, events | `tr_crew_stop_arrive`, `tr_crew_attendance_save` (batch), `tr_crew_rider_search`, `tr_crew_extra_rider_add`, `tr_crew_event_save` |
| gps/pings | `tr_crew_gps_pings` (batch; vehicle and trip come from the crew member's trip in progress) |
| expenses, fuel-logs, services, leaves, vehicle-changes, vehicles | `tr_crew_expenses` / `_expense_save`, `tr_crew_fuel_logs` / `_fuel_save`, `tr_crew_services` / `_service_save`, `tr_crew_leaves` / `_leave_save` / `_leave_cancel`, `tr_crew_vehicle_changes` / `_vehicle_change_save`, `tr_crew_vehicles` |
| uploads/presign | Edge Function `crew-upload` |
| me/trips, me/km | `tr_crew_history(token, month)` |

Errors keep the contract's shape: the server raises `CODE: message`, and the app turns it into `{code, message, details}`.

## 10. Phases

| Phase | App | Database and desktop |
|---|---|---|
| P1 (done) | Project, login, lock, home, offline store, sync engine | Sessions, devices, passwords, OTP, `tr_crew_trips`; Transport Staff: app password and devices |
| P2 (done) | Driver flow: check-in, checklist, start, status, expenses, end, SOS | Trip columns, checklist, expenses, odometer trigger, close check; Transport Setup: app rules and checklist items; Daily Trips: cancel reason |
| P3 (done) | Attender flow, extra riders, staff riders, close check | Rider changes, stop arrival, rider search; Transport Setup: the two rider rules; Daily Trips' Riders window shows the crew's marks |
| P4 (done) | Leave, fuel, service, alternate vehicle, my records | Those tables and calls; desktop **Crew Requests** (and the office's approval of riders the crew add) |
| P5 (done) | Phone GPS, notifications, Tamil, hardening, release build and in-app update | Tracking mode (Vehicles), `tr_crew_gps_pings`, stops by GPS, parents told from the marks (Transport Setup); GitHub Actions release workflow |

Each phase ends with: files changed, how to run, tests added, what is left.

## 11. Still needed from you later

- **Supabase project for the released app:** the transport module is on `esgguehqlymultdyccae`; the parent app and the desktop installer use `xjdvrrcmvyjocxynmhql` (the installer's note calls it the old school project). The crew app and the parent app's School Bus screen only work on a project that has transport. Which one is live for the school?
- **GitHub:** OK to create the private repo `fit_transport_crew` (P5, for release builds). The workflow (`.github/workflows/android.yml`) is ready; it needs the release key as repository secrets.
- **Release key:** made on this PC (`E:\Android\keys\fit_transport_crew_release.jks`, its passwords in `android/key.properties`, not committed). Keep a copy of both somewhere safe: an APK signed with another key cannot update the phones.
- **Publishing an update:** `tool/publish_release.ps1` with the service-role key of the project the app talks to.
- **SMS:** a DLT template for the crew OTP, if the parents' template cannot be reused.
- **Test phone:** an Android phone with USB debugging on, to run the app from this PC.
