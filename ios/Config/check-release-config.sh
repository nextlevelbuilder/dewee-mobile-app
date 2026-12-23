#!/bin/sh
# Stops an archive whose server settings cannot work. XcodeGen embeds this file as a build phase
# (project.yml); Xcode passes the settings in the environment. Ordinary builds and tests are not
# checked, so a checkout without a server still builds. Prints no secret: these settings are public.
set -eu

[ "${ACTION:-build}" = "install" ] || exit 0

failed=0
fail() {
  echo "error: $1"
  failed=1
}

host_of() {
  value=${1#https://}
  value=${value%%/*}
  value=${value%%:*}
  value=${value%.}
  printf '%s' "$value" | tr '[:upper:]' '[:lower:]'
}

relay=${DEWEE_RELAY_BASE_URL:-}
redirect=${DEWEE_OAUTH_REDIRECT_URI:-}
relay_host=$(host_of "$relay")

for name in DEWEE_RELAY_BASE_URL DEWEE_OAUTH_REDIRECT_URI DEWEE_SUPPORT_URL DEWEE_PRIVACY_URL; do
  eval "value=\${$name:-}"
  case "$value" in
    https://?*) ;;
    *) fail "$name must be an https URL in an archive." ;;
  esac
done
case "$relay" in
  *[?#@]*) fail "DEWEE_RELAY_BASE_URL must be https://<host>/api/client/v1." ;;
  https://*/api/client/v1 | https://*/api/client/v1/) ;;
  *) fail "DEWEE_RELAY_BASE_URL must be https://<host>/api/client/v1." ;;
esac
# The only path the server accepts for this client.
case "$redirect" in
  *[?#@]*) fail "DEWEE_OAUTH_REDIRECT_URI must be https://<host>/oauth/client/ios/callback." ;;
  https://*/oauth/client/ios/callback) ;;
  *) fail "DEWEE_OAUTH_REDIRECT_URI must be https://<host>/oauth/client/ios/callback." ;;
esac
[ -n "${DEWEE_OAUTH_CLIENT_ID:-}" ] || fail "DEWEE_OAUTH_CLIENT_ID is empty."

case "$relay_host" in
  *.invalid | invalid | "")
    if [ "${DEWEE_ALLOW_PLACEHOLDER_RELAY:-NO}" = "YES" ]; then
      echo "warning: this archive keeps the placeholder relay and cannot reach any server. Never distribute it."
    else
      fail "The relay is still the .invalid placeholder. Set the server in Config/Release.local.xcconfig (see Config/Release.xcconfig)."
    fi
    ;;
  *)
    [ "$relay_host" = "$(host_of "$redirect")" ] ||
      fail "The relay host and the sign-in redirect host differ, so sign-in cannot return to the app."
    case "$relay_host" in
      staging.*) echo "warning: this archive talks to a staging server." ;;
    esac
    ;;
esac

exit "$failed"
