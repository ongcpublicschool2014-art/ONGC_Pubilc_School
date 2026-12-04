# GPS gateway: trackers that send to an IP address and port

Most schools need nothing from this folder. These already work with the school's GPS address and no extra server:
- phones with the Traccar Client app;
- any tracker whose own platform (app or website) can forward data to a web address.

See [the GPS address README](../supabase/functions/gps-ingest/README.md).

This folder is for trackers that can only send to an **IP address and port**, such as GT06/Concox, Teltonika, Coban, Queclink and most AIS-140 boxes. A Supabase database can't receive those connections. For them, the school runs **Traccar**, free GPS software that understands 200+ tracker protocols. Traccar passes every position on to the school's GPS address.

```
tracker --(IP + port)--> Traccar on the school's PC or server --(HTTPS)--> school's GPS address --> FIT School
```

Each school has its own gateway, linked to its own database.

## Before you start

On the school's Supabase project:
- `gps-ingest` is installed. `supabase\deploy_school_functions.cmd` installs it.
- `GPS_INGEST_KEY` is set. See `scripts\secret_keys_for_new_db.txt`.

You also need **a fixed public IP** from the internet provider, because the trackers are set to that IP.

## Windows PC at the school (always on)

1. Install Traccar for Windows from https://www.traccar.org/download/ (Next, Next, Finish).
2. Copy `setup_gps_gateway.cmd` to that PC and double-click it.
3. Paste the school's project address, then type its GPS key.

It checks the key with the school's GPS address before it changes anything. Then it:
- sets Traccar to forward every position,
- opens the tracker ports in the Windows firewall,
- restarts Traccar.

The old settings file is kept next to the new one, as `traccar.xml.before-fit-<date>`.

## Linux cloud server

```
sudo bash setup_gps_gateway.sh <project ref>
```

This does the same, and also installs Traccar if it's missing. Then allow the tracker ports in the cloud provider's firewall. Don't open port 8082 to everyone: use an SSH tunnel to see Traccar's page.

## Then, for each tracker

1. Find its model at https://www.traccar.org/devices/. That page shows the **port**, for example:
   - Concox GT06N: 5023
   - Teltonika FMB920: 5027
   - Coban TK103-2B: 5001
2. On a school PC, forward that port (TCP and UDP) in the internet router to the gateway PC.
3. Set the tracker to the public IP and that port. Usually this is an SMS command from the tracker's manual.
4. In FIT School, go to **Transport > Vehicles > GPS Devices** and add the tracker with its IMEI. Then use **GPS Mapping** to put it on its bus.
5. Open Traccar's page (http://localhost:8082 on the gateway PC). The tracker appears there when it connects. Traccar accepts trackers it doesn't know yet, so you don't need to add them in Traccar too.

## What the scripts set in `traccar.xml`

| Entry | Value |
|---|---|
| `forward.url` | `https://<ref>.supabase.co/functions/v1/gps-ingest?key=<GPS key>` |
| `forward.type` | `json` |
| `forward.retry.enable` | `true` |
| `database.registerUnknown` | `true` |
| `filter.enable`, `filter.invalid`, `filter.zero`, `filter.duplicate` | `true` |

Running a script again replaces these entries. It also removes `forward.json` and `forward.enable` from older guides.

The GPS key is stored in that file, so keep the gateway PC private.

To test without changing anything, set `FIT_DRYRUN=1` first.
