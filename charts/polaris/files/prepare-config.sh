#!/bin/sh
# Builds the server's application.properties in $OUT_DIR:
#   1. the properties the chart rendered,
#   2. with Ranger on, the embedded plugin's properties taken from the Ranger files KDPS provides
#      (ranger-polaris-security.xml, ranger-polaris-audit.xml),
#   3. the operator's overrides (last one wins in a properties file).
# With a PEM trust bundle, also builds a JKS truststore the JVM can read.
set -eu

CHART_DIR=/etc/polaris/chart
OUT_DIR=${OUT_DIR:-/deployments/config}
OUT="$OUT_DIR/application.properties"
PREFIX=polaris.authorization.ranger

cp "$CHART_DIR/application.properties" "$OUT"

# name<TAB>value lines of a Hadoop-style XML configuration file. Properties without a value are left out:
# Quarkus rejects an empty value for the typed Ranger settings (SRCFG00040) and stops.
xml_props() {
  tr -d '\r\n' < "$1" \
    | sed 's#</property>#\n#g' \
    | sed -n 's#.*<name>[[:space:]]*\([^<]*[^<[:space:]]\)[[:space:]]*</name>.*<value>\([^<][^<]*\)</value>.*#\1\t\2#p' \
    | sed 's/&lt;/</g; s/&gt;/>/g; s/&quot;/"/g; s/&apos;/'"'"'/g; s/&amp;/\&/g'
}

prop() { # key value: escapes backslashes for the properties format
  printf '%s=%s\n' "$1" "$(printf '%s' "$2" | sed 's/\\/\\\\/g')" >> "$OUT"
}

if [ "${RANGER_ENABLED:-false}" = "true" ]; then
  service_name="${RANGER_SERVICE_NAME:-}"
  tab=$(printf '\t')
  {
    echo
    echo "# --- Ranger plugin, from the KDPS Ranger files ---"
  } >> "$OUT"
  for f in /etc/polaris/ranger/security/*.xml; do
    [ -f "$f" ] || continue
    xml_props "$f" | while IFS="$tab" read -r name value; do
      case "$value" in *"{{"*|*"}}"*) continue ;; esac
      case "$name" in
        ranger.plugin.polaris.service.name)
          # used below when the chart was not given the service name
          printf '%s' "$value" > /tmp/ranger-service-name ;;
        ranger.plugin.polaris.policy.rest.ssl.config.file|ranger.plugin.polaris.policy.cache.dir)
          : ;; # the chart's mount points win
        ranger.plugin.polaris.ugi.initialize)
          prop "$PREFIX.authz.default.ugi.initialize" "$value"
          # The plugin logs in with its keytab, but Hadoop counts the login as Kerberos only when its own security is
          # on, which nothing in this pod sets (no core-site.xml): Ranger Admin then refuses the policy download
          # ("Unauthenticated access not allowed"). Force the Kerberos endpoint, which signs in through the JAAS
          # keytab entry (com.sun.security.jgss.krb5.initiate) the chart writes.
          [ "$value" = "true" ] && prop "$PREFIX.authz.default.forceSecureEndpointAccess" "true" ;;
        ranger.plugin.polaris.*)
          prop "$PREFIX.authz.default.${name#ranger.plugin.polaris.}" "$value" ;;
        xasecure.*)
          prop "$PREFIX.$name" "$value" ;;
      esac
    done
  done
  for f in /etc/polaris/ranger/audit/*.xml; do
    [ -f "$f" ] || continue
    xml_props "$f" | while IFS="$tab" read -r name value; do
      case "$value" in *"{{"*|*"}}"*) continue ;; esac
      case "$name" in
        xasecure.audit.destination.log4j|xasecure.audit.log4j.is.enabled|xasecure.audit.destination.log4j.*)
          # Polaris bundles Ranger's file, HDFS and Solr audit writers only: a log4j destination makes every
          # authorization fail (ClassNotFoundException: Log4JAuditDestination). Turned off below.
          : ;;
        xasecure.audit.*)
          # Ranger does not expand _HOST in the audit writer's principal.
          case "$name" in *.principal) value=$(printf '%s' "$value" | sed "s/_HOST/${POD_FQDN:-localhost}/g") ;; esac
          prop "$PREFIX.$name" "$value" ;;
      esac
    done
  done
  prop "$PREFIX.xasecure.audit.destination.log4j" "false"
  # Policy manager SSL file: rebuilt with the truststore and credential file where this pod mounts them
  # (the file KDPS renders may carry another chart's paths).
  ssl_src=$(ls /etc/polaris/ranger/ssl-src/*.xml 2>/dev/null | head -1 || true)
  if [ -n "$ssl_src" ] && [ -n "${RANGER_SSL_FILE:-}" ]; then
    mkdir -p "$(dirname "$RANGER_SSL_FILE")"
    {
      echo '<?xml version="1.0" encoding="UTF-8"?>'
      echo '<configuration>'
      xml_props "$ssl_src" | while IFS="$tab" read -r name value; do
        case "$name" in
          xasecure.policymgr.clientssl.truststore)
            [ -n "${RANGER_TRUSTSTORE:-}" ] && value="$RANGER_TRUSTSTORE" ;;
          xasecure.policymgr.clientssl.truststore.credential.file)
            [ -n "${RANGER_CRED_FILE:-}" ] && value="jceks://file$RANGER_CRED_FILE" ;;
        esac
        value=$(printf '%s' "$value" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')
        printf '  <property><name>%s</name><value>%s</value></property>\n' "$name" "$value"
      done
      echo '</configuration>'
    } > "$RANGER_SSL_FILE"
    prop "$PREFIX.authz.default.policy.rest.ssl.config.file" "$RANGER_SSL_FILE"
  fi
  if [ -z "$service_name" ] && [ -f /tmp/ranger-service-name ]; then
    service_name=$(cat /tmp/ranger-service-name)
  fi
  if [ -z "$service_name" ]; then
    echo "ranger: no Ranger service name (ranger.serviceName, or ranger.plugin.polaris.service.name in the security file)" >&2
    exit 1
  fi
  if ! grep -q "^$PREFIX.authz.default.policy.rest.url=" "$OUT"; then
    echo "ranger: the security file gives no ranger.plugin.polaris.policy.rest.url (the Ranger Admin address)" >&2
    exit 1
  fi
  # serviceName is mandatory; the service NAME is bound to the plugin's service TYPE "polaris".
  prop "$PREFIX.service-name" "$service_name"
  prop "$PREFIX.authz.init.services" "$service_name"
  prop "$PREFIX.authz.service.$service_name.servicetype" "polaris"
fi

if [ -s "$CHART_DIR/overrides.properties" ]; then
  { echo; echo "# --- overrides ---"; cat "$CHART_DIR/overrides.properties"; } >> "$OUT"
fi

# PEM trust bundle -> JKS (the JVM cannot read a PEM bundle as its truststore)
if [ -f /etc/polaris/truststore-src/ca.crt ]; then
  pem=/etc/polaris/truststore-src/ca.crt
  jks="$OUT_DIR/truststore.jks"
  rm -f "$jks"
  # Start from the JVM's own CAs: the bundle adds to them (public S3 endpoints keep working).
  for cacerts in "${JAVA_HOME:-/nonexistent}/lib/security/cacerts" /etc/pki/java/cacerts; do
    if [ -f "$cacerts" ]; then
      keytool -importkeystore -noprompt -srckeystore "$cacerts" -srcstorepass changeit \
        -destkeystore "$jks" -deststoretype JKS -deststorepass changeit >/dev/null 2>&1 || true
      break
    fi
  done
  i=0
  tmp=$(mktemp -d)
  awk -v dir="$tmp" '/-----BEGIN CERTIFICATE-----/{n++} n{print > (dir "/cert-" n ".pem")}' "$pem"
  for c in "$tmp"/cert-*.pem; do
    [ -f "$c" ] || continue
    i=$((i + 1))
    keytool -importcert -noprompt -alias "ca-$i" -file "$c" -keystore "$jks" -storetype JKS -storepass changeit >/dev/null
  done
  rm -rf "$tmp"
  echo "truststore: $i certificate(s) imported from the PEM bundle"
fi

echo "application.properties ready ($(grep -c '=' "$OUT") entries)"
