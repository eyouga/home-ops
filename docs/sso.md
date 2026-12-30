# Sign-in

Every route asks for **Authelia** (`apps/authelia`, at `auth.eyouga.fr`), either by
OIDC or through a forward-auth `Middleware` in the app's namespace. There is no
second way in around it: an app's own password login is turned off or given a
random password. Machine credentials stay (app passwords, access tokens, API
keys), each revocable on its own.

## How it works

- `config/configuration.yml` is Authelia's configuration; `users.sops.yaml` holds
  the accounts and their groups, and `access_control` decides which group may open
  which app. `secrets.sops.yaml` holds the rest. Authelia has its own Postgres.
- **Sessions live in memory: any change to Authelia's configuration signs everyone
  out.** Its template filter also reads comments, so no template syntax in them.
- Each OIDC client's secret exists twice: a PBKDF2 digest in Authelia's
  configuration, the plaintext in the app's `oidc.sops.yaml`.

| App | Sign-in |
|---|---|
| Grafana, Forgejo | OIDC |
| Nextcloud | OIDC (`user_oidc`) |
| Jellyfin | OIDC through the SSO plugin (an init container installs it); TV and phone apps through Quick Connect |
| Home Assistant | OIDC through `auth_oidc` (an init container installs it) |
| Trilium | OIDC (its own); its desktop and Android apps pair once with its password, then sync |
| clockblock | OIDC (its own); its Mac and Android apps each hold a token, got once with a code from its page |
| Seerr | forward-auth, then Jellyfin's Quick Connect |
| the *arrs, Transmission, homepage, speedtest, Prometheus, Alertmanager | forward-auth |

Each forward-auth route keeps one harmless open path (`/ping`, a favicon,
`/-/healthy`), so homepage's status dots and the blackbox probes still test the
route, the certificate and the app. The *arrs trust the header (`Auth Method:
External`) and set their allowed hosts by environment.

## Adding an app

- **OIDC:** a client in Authelia's `configuration.yml`, its digest in Authelia's
  `secrets.sops.yaml`, the plaintext in the app's `oidc.sops.yaml`, a `hostAliases`
  entry for `auth.eyouga.fr`, and egress to Traefik in the app's NetworkPolicy.
  The digest, from the plaintext, with nothing printed (nixpkgs' authelia is broken,
  and the pod's CLI reads the password from a terminal or its command line only):

  ```sh
  d=$(sops decrypt --extract '["data"]["<key>"]' apps/<app>/oidc.sops.yaml | base64 -d |
    python3 -I -c 'import sys,os,hashlib,base64;p=sys.stdin.buffer.read();s=os.urandom(16);b=lambda x:base64.b64encode(x).decode().rstrip("=").replace("+",".");print("$pbkdf2-sha512$310000$"+b(s)+"$"+b(hashlib.pbkdf2_hmac("sha512",p,s,310000,64)))') &&
    sops set apps/authelia/secrets.sops.yaml '["stringData"]["oidc-<app>"]' "\"$d\""
  ```

  Authelia's `crypto hash validate` accepts its digests and refuses a wrong password
  (checked 2026-12-24).
- **Forward-auth:** copy the `Middleware` and the two rules from
  `apps/sonarr/route.yaml`, and add the app to `access_control`.
- **A route in a new namespace:** Traefik ignores it until the namespace is in both
  `namespaces` lists in Traefik's `release.yaml` and in Traefik's NetworkPolicy
  egress, with a RoleBinding to `traefik-read-secrets` next to the route (copy it from
  `apps/sonarr/route.yaml`). `scripts/ci/traefik.sh` fails until all four agree.

## Accounts

`sops edit apps/authelia/users.sops.yaml`. A new password is a new argon2id digest:

```sh
nix shell nixpkgs#libargon2 -c sh -c \
  'printf %s "$PW" | argon2 "$(openssl rand -hex 16)" -id -t 3 -k 65536 -p 4 -l 32 -e'
```

The portal can't change passwords: the file is read-only to Authelia.

## Worth knowing

- **Jellyfin's SSO plugin:** rename an account **before** its first SSO login, or the
  plugin creates a new one. Accounts it creates carry its own provider,
  `SSOController`, which Jellyfin treats as invalid: every password is refused, and a
  password change silently does nothing. `POST /sso/Unregister/<user>` with the
  default provider's name undoes it. SSO-only takes effect only when saved through
  the plugin's page or API, or when a link is created. The account links live in
  `SSO-Auth.xml`, and the init container keeps them across restarts.
- **Nextcloud's passwords:** `OC_PASS=… occ user:resetpassword --password-from-env`
  kills the old password at once; app passwords survive it. Re-test before relying on
  a change there.
- **Nextcloud and Authelia's LAN address:** see `allow_local_remote_servers` in
  `apps/nextcloud/config/zz-k8s.config.php`.
- **Trilium's password** stays a machine credential once OIDC is on: the web's form
  then goes to Authelia, but the password still pairs a desktop or Android app and
  makes the web clipper's token (`/api/login/token`). Keep it long, in the vault.
  Its OIDC is live only once "Sign-in with" is OpenID and the account is connected
  ([manual-state.md](manual-state.md)).
- **clockblock** makes an account for whoever Authelia lets in, at their first
  sign-in: its client's `authorization_policy` is the only gate. Taking someone out
  of Authelia ends their session within 12 hours, but their devices keep syncing
  until `user disable` ([manual-state.md](manual-state.md)).
- **Authelia answers 401** instead of redirecting without `Accept: text/html`, and
  200 on any path: a probe of it checks the page's content.

## NetBird

NetBird's own OIDC provider (Dex, at `netbird.eyouga.fr/oauth2`) signs in its
dashboard and its clients. Authelia is a connector inside it, kept in NetBird's
database: the dashboard is the only way to add one. Set up once, on the LAN:

1. Open `https://netbird.eyouga.fr` and create the owner account: local, and only
   until step 4. Its wizard: Remote Network Access, the subnet `192.168.1.0/24`,
   then skip at the routing peer: the cluster's router joins with a setup key of
   its own (`apps/netbird/router.sops.yaml`), made under Setup Keys with the
   group **Routing Peers**.
2. Settings → Identity Providers → Add, Generic OIDC: client id `netbird`, issuer
   `https://auth.eyouga.fr`, and the plaintext of `apps/netbird/oidc.sops.yaml`
   (`sops decrypt --extract '["data"]["client-secret"]' … | base64 -d | pbcopy`).
3. The `netbird` client in Authelia's `configuration.yml`. Its redirect is
   `https://netbird.eyouga.fr/oauth2/callback`: Dex sends no connector id, whatever
   the docs show (read from its redirect to Authelia, 2026-12-24).
4. Sign in through Authelia in a private window: the new user waits for approval.
   As the local owner, approve it and make it Owner.
5. `localAuthDisabled: true` in `apps/netbird/config/config.yaml`. NetBird refuses
   it while no connector exists; the local account stays in its database, unusable.

A local password lost before step 5 (it happened, 2026-12-24): NetBird's admin CLI,
with the new password on stdin.

```sh
read -rs 'pw?New password: ' && print -rn -- "$pw" | kubectl -n netbird exec -i deploy/netbird-server -- \
  /go/bin/netbird-server admin user change-password --config /etc/netbird/config.yaml \
  --email <the local account> --password-file - ; unset pw
```

## Public apps

A route is public only through Traefik's `public` listener: the namespace label
`eyouga.fr/public: "true"` **and** `sectionName: public` on the route. Everything
else is LAN only.

Two apps are public: NetBird, for its peers (gRPC, `/relay`, `/oauth2`), and
Authelia, where NetBird's sign-in leads. Every other app, Nextcloud and Jellyfin
included, is reached from away through NetBird (decided 2026-12-24): the internet
sees two sign-in pages and NetBird's own traffic (its UDP ports included), nothing
else.
