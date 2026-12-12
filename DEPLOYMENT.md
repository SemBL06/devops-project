# DevOps self-hostingstack

De projectroot bevat één Docker Compose-stack voor Ubuntu: Traefik, Authelia, WiGLE CSV Viewer, WordPress/MariaDB, Uptime Kuma, Linkwarden/PostgreSQL/Meilisearch, Excalidraw en deze statische architectuurpagina.

## Cloudflare vooraf instellen

De app-adressen zijn `architecture`, `wigle`, `wordpress`, `uptime`, `linkwarden`, `mealie`, `excalidraw` en `authelia`, in dit voorbeeld allemaal onder `devops.forageek.com`.

1. Maak een Cloudflare API-token voor Traefik met `Zone / DNS / Edit` en `Zone / Zone / Read`, beperkt tot zone `forageek.com`; zet dit in `CF_DNS_API_TOKEN`.
2. Maak daarnaast een afzonderlijke token voor de DDNS-container met dezelfde beperkte zone-rechten. Zet deze in `CF_DDNS_API_TOKEN` en de Zone ID uit het domeinoverzicht in `CF_ZONE_ID`.
3. Maak één `A`-record met naam `*.devops`, initieel naar je huidige publieke IPv4-adres. Zet het op **DNS only** (grijze wolk). Verwijder eventuele losse app-A-records, want die overschrijven het wildcard-record. De DDNS-container vereist een bestaand record en werkt het meteen bij start en daarna elke vijf minuten bij. `CF_RECORD_NAME` kan het record aanpassen.
4. Zet `DDNS_PUID` en `DDNS_PGID` in `.env` op de UID/GID van de Linux-gebruiker die de projectdata-map bezit (controleer met `id -u` en `id -g`). Optioneel kan `DISCORD_URI` een Discord webhook bevatten voor meldingen.
5. Reserveer in je router een vast LAN-adres voor de Ubuntu-server en forward TCP 80 en 443 naar dat adres. Sta op de server alleen die publieke poorten toe en beperk SSH tot je beheer-IP. DDNS lost CGNAT niet op: je internetverbinding moet inkomend verkeer naar je publieke IPv4 kunnen ontvangen. DNS-only maakt het thuis-IP zichtbaar in DNS.
6. Configureer rclone crypt voor Google Drive. Een aparte back-upschijf is optioneel: standaard worden lokale snapshots onder `./backups` opgeslagen en daarna met rclone gekopieerd. Wil je toch een aparte schijf, mount die persistent (bijvoorbeeld via `/etc/fstab`), zet `BACKUP_MOUNT` op het mountpoint en `BACKUP_ROOT` op een map daarbinnen.

Deze hostnamen hebben twee labels vóór `forageek.com`. Cloudflare Universal SSL dekt diepere labels niet in een normale full-zone setup, waardoor een proxied hostname zoals `architecture.devops.forageek.com` de browserfout `ERR_SSL_VERSION_OR_CIPHER_MISMATCH` kan geven. Daarom houdt de DDNS-container de records op DNS-only en levert Traefik een Let’s Encrypt wildcardcertificaat via Cloudflare DNS-01. Wil je Cloudflare-proxying gebruiken, configureer dan eerst certificaatdekking voor deze hostnamen bij Cloudflare (bijvoorbeeld Total TLS of een Advanced Certificate); daarna kun je `CF_PROXY` op `true` zetten. De DNS-01-challenge vereist geen publiek bereikbare HTTP-route.[Cloudflare SSL-beperkingen](https://developers.cloudflare.com/ssl/edge-certificates/universal-ssl/limitations/) · [Traefik DNS-01](https://doc.traefik.io/traefik/reference/install-configuration/tls/certificate-resolvers/acme/)

## Eenmalige installatie op Ubuntu

Vereist: Docker Engine met Compose-plugin 2.17 of hoger, Git, `rclone`, `gzip` en `tar`.

### Docker Engine instaleren

Volg de stappen van de officiële documentatie: [Docker Docs](https://docs.docker.com/engine/install/ubuntu/#install-using-the-repository)

### Rclone

Rclone is software om makkelijk je server te verbinden aan Cloud storage. In dit voorbeeld wordt gebruik gemaakt van Google Drive.

#### Installatie

Bekijk de documentatie: [RClone documentatie](https://rclone.org/downloads/#script-download-and-install)

#### Configuratie

Clone deze repository naar bijvoorbeeld `/opt/devops-stack`.

```bash
cd /opt/devops-stack
cp .env.example .env
nano .env
```

Vul alle `required` velden in `.env` vooraf in, inclusief `AUTHELIA_ADMIN_EMAIL` en `AUTHELIA_GUEST_EMAIL`. Deze e-mailadressen worden als OIDC-claim aan WordPress geleverd. `AUTHELIA_ADMIN_DISPLAYNAME` en `AUTHELIA_GUEST_DISPLAYNAME` zijn optioneel; zonder waarde gebruikt bootstrap `Admin` en `Guest`. Gebruik unieke waarden voor elke database en app-secret; `openssl rand -hex 32` maakt een geschikte willekeurige waarde. Vul `AUTHELIA_ADMIN_PASSWORD_HASH` en `AUTHELIA_GUEST_PASSWORD_HASH` in met Authelia-compatibele Argon2id-hashes.
Bijvoorbeeld:

```bash
docker run --rm -it authelia/authelia:latest authelia crypto hash generate argon2
```

Zet elke hash tussen enkele quotes in `.env`, zodat de `$`-tekens behouden blijven. Bootstrap genereert daarmee de twee gebruikers in `data/authelia/users_database.yml`, inclusief e-mail en weergavenaam. Het bestand wordt bij elke bootstrap opnieuw gegenereerd; wijzig deze accountgegevens in `.env` in plaats van het gegenereerde bestand. De accounts krijgen dezelfde toegang tot alle afgeschermde apps. `.env` wordt genegeerd door Git en door het script op modus `600` gezet. Zet voor DDNS `DDNS_PUID`/`DDNS_PGID` op de eigenaar van de projectmap en laat `DISCORD_URI` leeg als je geen meldingen wilt.

Maak ook een willekeurige Linkwarden OIDC-clientsecret en de Authelia PBKDF2-SHA512-digest ervan. Voer dit commando uit en zet de getoonde `Password` in `LINKWARDEN_AUTHELIA_CLIENT_SECRET` en de `Digest` (tussen enkele quotes) in `LINKWARDEN_AUTHELIA_CLIENT_SECRET_HASH` in `.env`:

```bash
docker run --rm authelia/authelia:4.39.28 authelia crypto hash generate pbkdf2 --variant sha512 --random --random.length 72 --random.charset rfc3986
```

Genereer op dezelfde manier een aparte WordPress OIDC-clientsecret en digest. Zet `Password` in `WORDPRESS_AUTHELIA_CLIENT_SECRET` en de `Digest` (tussen enkele quotes) in `WORDPRESS_AUTHELIA_CLIENT_SECRET_HASH` in `.env`. Gebruik nooit hetzelfde geheim voor beide clients.

Genereer ook een aparte Mealie OIDC-clientsecret en digest. Zet `Password` in `MEALIE_AUTHELIA_CLIENT_SECRET` en de `Digest` (tussen enkele quotes) in `MEALIE_AUTHELIA_CLIENT_SECRET_HASH` in `.env`. `MEALIE_VERSION` bepaalt de Mealie image-tag (standaard `latest`).

Bootstrap maakt een OIDC-HMAC-secret en een RSA-2048 ondertekeningssleutel aan in `data/authelia/secrets/` als deze nog niet bestaan. Bewaar deze map in back-ups; de sleutel moet stabiel blijven zodat bestaande OIDC-sessies/tokens valide blijven.

Start alle containers met één commando:

```bash
./scripts/bootstrap.sh
```

De bootstrap controleert Docker Compose, verplichte configuratie en de rclone-remote. Als `BACKUP_MOUNT` is ingevuld, controleert hij ook dat die schijf gemount is en dat `BACKUP_ROOT` erop staat. Daarna valideert hij de Compose-configuratie en bouwt/start hij de stack.

## Eerste app-configuratie

- **Authelia**: de portal staat op `https://authelia.devops.forageek.com`. De instellingen en toegangsregels staan in `authelia/configuration.yml`; de gebruikers komen uit de hashes in `.env`. Er is geen webconfiguratie of aparte databasecontainer nodig. Traefik ForwardAuth beveiligt WiGLE, Uptime Kuma en Excalidraw. De middleware staat in `traefik/dynamic/authelia.yml`. Als `PROJECT_DOMAIN` wijzigt, pas dan ook het cookie-domein en de Authelia-URL in `authelia/configuration.yml` aan.
- **Linkwarden**: aanmelding verloopt via de Authelia-knop met OpenID Connect; lokale wachtwoordaanmelding is uitgeschakeld. Authelia maakt de eerste Linkwarden-account aan wanneer je de eerste keer inlogt. Linkwarden staat niet achter ForwardAuth zodat de OIDC-callback rechtstreeks bij de applicatie aankomt.
- **Mealie**: open `https://mealie.devops.forageek.com` en meld aan via OpenID Connect. Eerste login maakt automatisch een Mealie-account aan; de Authelia-groep `admins` krijgt de Mealie-beheerrol en `guests` de gebruikersrol. Mealie staat niet achter ForwardAuth zodat de OIDC-callback rechtstreeks bij de applicatie aankomt. De data wordt persistent opgeslagen in `data/mealie`.
- **WordPress**: open de hostname en voltooi de installatie. Publieke pagina's zijn toegankelijk zonder Authelia; WordPress beschermt `/wp-admin` met zijn eigen sessie. Installeer in WordPress de plugin **OpenID Connect Generic Client** van daggerhart. Stel bij **Settings → OpenID Connect Client** de loginmethode in op de OpenID Connect-knop, en configureer client-ID `wordpress`, het `WORDPRESS_AUTHELIA_CLIENT_SECRET`, scope `openid profile email offline_access`, endpoints `https://authelia.devops.forageek.com/api/oidc/{authorization,userinfo,token}`, identity key `sub`, nickname key `preferred_username`, email `{email}` en display name `{name}`. Schakel SSL-verificatie niet uit, zet refresh tokens aan en schakel lokale WordPress-wachtwoordaanmelding uit nadat SSO is bevestigd. De toegestane callback is `https://wordpress.devops.forageek.com/wp-admin/admin-ajax.php?action=openid-connect-authorize`. De database blijft alleen bereikbaar op het interne Compose-netwerk.
- **Uptime Kuma**: maak de beheerder aan bij de eerste opening. De opslag gebruikt een lokale volume-map, geschikt voor SQLite-locking.
- **WiGLE**: CSV-bestanden worden door de browser verwerkt en niet naar de server opgeslagen.
- **Cloudflare DDNS**: controleer logs met `docker compose logs -f cloudflare-ddns`. De container werkt alleen het bestaande wildcard-A-record bij. Voeg geen AAAA-record toe tenzij je IPv6 afzonderlijk configureert.
- **Excalidraw**: de self-hosted image is een editor; delen, samenwerking en serveropslag zijn niet beschikbaar. Exporteer tekeningen vanuit de browser.

Authelia verwerkt de login centraal vóór afgeschermde applicaties en levert OIDC-aanmelding voor Linkwarden, Mealie en WordPress. De WordPress-site blijft publiek bereikbaar; WordPress-login via `/wp-login.php` gebruikt Authelia. De architectuurpagina is publiek.

## Back-ups, herstel en updates

De dagelijkse back-up bewaart PostgreSQL- en MariaDB-dumps, overige persistente data (inclusief Authelia’s SQLite-bestand), deploymentbestanden en `.env` lokaal onder `BACKUP_ROOT` (standaard `./backups`) en kopieert de snapshot via rclone naar de crypt-remote. Authentik-bestanden die eventueel nog op de host staan worden niet verwijderd, maar zijn niet meer nodig. Een aparte schijf is optioneel. Als `BACKUP_MOUNT` wel is ingesteld, stopt het script veilig wanneer die schijf niet gemount is. Standaardretentie is 30 dagelijkse en 12 maandelijkse snapshots.

```bash
./scripts/backup.sh
./scripts/recover.sh 20261111T040000Z
./scripts/recover.sh 20261111T040000Z --remote
./scripts/update.sh
```

Recovery vereist een exact snapshot-ID uit de map `BACKUP_ROOT`. Bij herstel vanuit rclone geef je `--remote` op of gebruik je het als de lokale snapshot ontbreekt. Herstel stopt de stack, vervangt persistentie, importeert de database-dumps, start Compose opnieuw en wacht op healthchecks. Als een stack draait, maakt recovery eerst een veiligheidsback-up. De huidige data wordt vervangen door de gekozen snapshot. Snapshots van vóór de Authelia-migratie blijven bewaard, maar worden door deze versie niet hersteld.

Installeer automatische schema’s eenmalig met rootrechten:

```bash
sudo ./scripts/install-timers.sh
```

Dat zet een dagelijkse back-uptimer en wekelijkse update op zondag 04:00 UTC. Updates maken eerst een back-up, weigeren een Git-werkboom met lokale wijzigingen, halen Git en images op en herstarten de Compose-stack. Controleer resultaten met `systemctl list-timers 'devops-stack-*'` en `journalctl -u devops-stack-backup.service -u devops-stack-update.service`.

## Handige beheercommando’s

```bash
docker compose ps
docker compose logs -f
docker compose pull
docker compose up -d --build
```

Gebruik `docker compose down` om te stoppen. Gebruik geen `docker compose down -v`: daarmee zouden persistente data-volumes verwijderd worden.
