# Set outside git

Config lives in git wherever an app allows it. These settings can't: they're
held in an app's UI or database, so a rebuilt app needs them set again. Secrets
appear here only as variables, read from the app's `*.sops.yaml`.

## Sign-in providers

**Forgejo:**

```sh
forgejo admin auth add-oauth --name authelia --provider openidConnect \
  --key forgejo --secret "$OIDC_CLIENT_SECRET" \
  --auto-discover-url https://auth.eyouga.fr/.well-known/openid-configuration \
  --scopes openid --scopes profile --scopes email --scopes groups --skip-local-2fa
```

**Nextcloud** (`occ`, in the `nextcloud` container):

```sh
occ app:install user_oidc
occ user_oidc:provider authelia --clientid=nextcloud --clientsecret="$OIDC_CLIENT_SECRET" \
  --discoveryuri=https://auth.eyouga.fr/.well-known/openid-configuration \
  --scope="openid profile email" --unique-uid=0 --mapping-uid=preferred_username \
  --mapping-display-name=name --mapping-email=email --group-provisioning=0
occ config:app:set --type=string --value=0 user_oidc allow_multiple_user_backends
```

**Trilium:** the provider is in git (`apps/trilium/release.yaml`); using it is a
choice in its database. In Options → Password & Auth: "Sign-in with" OpenID
Connect, then "Connect account" and sign in through Authelia. Until both, its
password form stays open.

Grafana, Jellyfin and Home Assistant take their sign-in from files in git.

## In an app's UI

- **Jellyfin:** NVENC and NVDEC hardware transcoding (Dashboard → Playback); the
  libraries, at `/media/{films,series,music}`; plugins from the catalogue.
- **Seerr:** its first-run wizard (the Jellyfin connection, Sonarr and Radarr),
  saved in its own `settings.json` on its volume.
- **The *arrs:** root folders under `/data/media`, Transmission as the download
  client (each with its own category), and Prowlarr's indexers, synced to the
  others. Quality profiles are in git (`apps/recyclarr`).
- **Trilium:** its knowledge base came from a desktop app, which pushed it into the
  empty server at its first sync (Options → Sync, the server's address, "Test
  sync"). A rebuilt server takes the same path, or its own backups from the volume.
- **clockblock:** its accounts, devices and rules, in its database. The first
  sign-in makes the account; the page then gives a code to type in the app, once,
  for each device. The rules come from the first device that joins. Shutting an
  account has no button: `kubectl -n clockblock exec deploy/clockblock --
  /bin/clockblock-server`, then `user list` and `user disable <user>`. `check`, the
  same way, tests its settings, its database and Authelia.
- **NetBird:** its access rules, in its dashboard. They alone keep the LAN to the
  admin (`apps/netbird/networkpolicy.yaml` lets the routing peer reach all of it),
  so set them before anyone else joins:
  - The network's resources: `192.168.1.201/32` and `192.168.1.202/32` in the group
    **Home apps**; `192.168.1.80/32` and `212.27.38.253/32` (the Freebox) in **Home
    admins**; `192.168.1.0/24` in no group. The single addresses are for a network
    that is also `192.168.1.x`, where the whole subnet can't work.
  - Policies: **Users** → **Home apps**; **Admins** → **Home admins**; **Me** (the
    admin's own group) → `192.168.1.0/24`, → **Users** and ↔ **Me**. Delete the
    wizard's own, **Default** (All ↔ All) included.
- **Home Assistant:** its integrations. Transmission's is
  `transmission.transmission.svc`, port 9091, no login.
