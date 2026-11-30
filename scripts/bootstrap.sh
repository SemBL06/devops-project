#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
fail() { printf 'bootstrap: %s\n' "$*" >&2; exit 1; }
[[ -f .env ]] || fail 'Missing .env. Copy .env.example to .env and fill its required values first.'
set -a
# shellcheck disable=SC1091
source .env
set +a
required_vars=(PROJECT_DOMAIN ACME_EMAIL CF_DNS_API_TOKEN DDNS_PUID DDNS_PGID CF_DDNS_API_TOKEN CF_ZONE_ID CF_RECORD_NAME AUTHELIA_SESSION_SECRET AUTHELIA_STORAGE_ENCRYPTION_KEY AUTHELIA_ADMIN_PASSWORD_HASH AUTHELIA_GUEST_PASSWORD_HASH AUTHELIA_ADMIN_EMAIL AUTHELIA_GUEST_EMAIL LINKWARDEN_POSTGRES_PASSWORD LINKWARDEN_NEXTAUTH_SECRET LINKWARDEN_MEILI_MASTER_KEY LINKWARDEN_AUTHELIA_CLIENT_SECRET LINKWARDEN_AUTHELIA_CLIENT_SECRET_HASH WORDPRESS_DB_PASSWORD WORDPRESS_DB_ROOT_PASSWORD WORDPRESS_AUTHELIA_CLIENT_SECRET WORDPRESS_AUTHELIA_CLIENT_SECRET_HASH MEALIE_AUTHELIA_CLIENT_SECRET MEALIE_AUTHELIA_CLIENT_SECRET_HASH BACKUP_ROOT RCLONE_CONFIG RCLONE_REMOTE)
for name in "${required_vars[@]}"; do
  value="${!name:-}"
  [[ -n "$value" && "$value" != required && "$value" != *CHANGE_ME* ]] || fail "Set $name in .env before deploying."
done
for name in AUTHELIA_ADMIN_EMAIL AUTHELIA_GUEST_EMAIL; do
  value="${!name}"
  [[ "$value" != *' '* && "$value" == *@*.* ]] || fail "$name must be a valid email address."
done
for name in DDNS_PUID DDNS_PGID; do
  [[ "${!name}" =~ ^[0-9]+$ ]] || fail "$name must be a numeric user or group ID."
done
for name in AUTHELIA_ADMIN_PASSWORD_HASH AUTHELIA_GUEST_PASSWORD_HASH; do
  value="${!name}"
  [[ "$value" =~ ^\$argon2id\$v=19\$m=[0-9]+,t=[0-9]+,p=[0-9]+\$[A-Za-z0-9+/]+={0,2}\$[A-Za-z0-9+/]+={0,2}$ ]] || fail "$name must be a complete Argon2id hash. Quote the hash in .env so its dollar signs are preserved."
done
yaml_quote() {
  local value
  value="$(printf '%s' "$1" | sed "s/'/''/g")"
  printf "'%s'" "$value"
}
command -v docker >/dev/null || fail 'Docker is not installed.'
command -v openssl >/dev/null || fail 'Install OpenSSL before deployment.'
docker compose version >/dev/null 2>&1 || fail 'Docker Compose plugin is not available.'
command -v rclone >/dev/null || fail 'Install and configure rclone before deployment.'
[[ -r "$RCLONE_CONFIG" ]] || fail "Rclone config is not readable at $RCLONE_CONFIG."
if [[ -n "${BACKUP_MOUNT:-}" ]]; then
  mountpoint -q "$BACKUP_MOUNT" || fail "Optional backup disk is configured at $BACKUP_MOUNT but is not mounted. Mount it or clear BACKUP_MOUNT."
  case "${BACKUP_ROOT%/}/" in
    "${BACKUP_MOUNT%/}/"*) ;;
    *) fail "When BACKUP_MOUNT is set, BACKUP_ROOT must be located inside it." ;;
  esac
fi
export RCLONE_CONFIG
remote_name="${RCLONE_REMOTE%%:*}"
rclone listremotes | grep -Fxq "${remote_name}:" || fail "Rclone remote ${remote_name}: is not configured."
rclone config show "$remote_name" | grep -Fxq 'type = crypt' || fail "Rclone remote ${remote_name}: must be a crypt remote."
docker compose --env-file .env config --quiet || fail 'Compose configuration is invalid.'
mkdir -p data/traefik data/cloudflare-ddns data/authelia/secrets data/wordpress/{database,html} data/uptime-kuma data/linkwarden/{postgres,meilisearch,storage} data/mealie "$BACKUP_ROOT"
umask 077
[[ -s data/authelia/secrets/oidc_hmac_secret ]] || openssl rand -hex 32 > data/authelia/secrets/oidc_hmac_secret
[[ -s data/authelia/secrets/oidc_rsa_private_key.pem ]] || openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out data/authelia/secrets/oidc_rsa_private_key.pem
printf '%s' "$LINKWARDEN_AUTHELIA_CLIENT_SECRET_HASH" > data/authelia/secrets/linkwarden_client_secret_hash
printf '%s' "$WORDPRESS_AUTHELIA_CLIENT_SECRET_HASH" > data/authelia/secrets/wordpress_client_secret_hash
printf '%s' "$MEALIE_AUTHELIA_CLIENT_SECRET_HASH" > data/authelia/secrets/mealie_client_secret_hash
chmod 600 data/authelia/secrets/oidc_hmac_secret data/authelia/secrets/oidc_rsa_private_key.pem data/authelia/secrets/linkwarden_client_secret_hash data/authelia/secrets/wordpress_client_secret_hash data/authelia/secrets/mealie_client_secret_hash
{
  printf 'users:\n'
  printf '  admin:\n    disabled: false\n    displayname: %s\n    email: %s\n    password: "%s"\n    groups:\n      - admins\n' \
    "$(yaml_quote "${AUTHELIA_ADMIN_DISPLAYNAME:-Admin}")" "$(yaml_quote "$AUTHELIA_ADMIN_EMAIL")" "$AUTHELIA_ADMIN_PASSWORD_HASH"
  printf '  guest:\n    disabled: false\n    displayname: %s\n    email: %s\n    password: "%s"\n    groups:\n      - guests\n' \
    "$(yaml_quote "${AUTHELIA_GUEST_DISPLAYNAME:-Guest}")" "$(yaml_quote "$AUTHELIA_GUEST_EMAIL")" "$AUTHELIA_GUEST_PASSWORD_HASH"
} > data/authelia/users_database.yml
chmod 600 data/authelia/users_database.yml
chmod 700 data data/traefik data/authelia data/authelia/secrets "$BACKUP_ROOT"
chmod 600 .env
docker compose --env-file .env run --rm --no-deps authelia authelia config validate || fail 'Authelia configuration is invalid.'
docker compose --env-file .env up -d --build --remove-orphans --wait --wait-timeout 300
printf '\nStack is running. Open https://architecture.%s for service and setup instructions.\n' "$PROJECT_DOMAIN"
printf 'Install daily backup and weekly update timers with: sudo ./scripts/install-timers.sh\n'
