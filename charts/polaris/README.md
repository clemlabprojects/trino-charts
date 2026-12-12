# Apache Polaris (Clemlab)

Apache Polaris, the Iceberg REST catalog, as built by ODP, with its Console and MCP server. The three images
are built by the ODP pipeline from the Polaris packages of an ODP build, so a Polaris installed with this
chart runs the same binaries as an ODP cluster of that build.

| Component | Image | Port |
|---|---|---|
| Server (Iceberg REST catalog, management API) | `polaris` | 8181 (8443 with HTTPS), health 8182 |
| Console | `polaris-console` | 8080 |
| MCP server (streamable HTTP, `/mcp`) | `polaris-mcp` | 8000 |

KDPS installs and configures this chart (service `POLARIS`). The values under `global.security`,
`accessControl`, `ranger` and `hadoopConf` follow the same contract as the Clemlab Trino chart.

## What the chart does

- **Database.** With `persistence.type=relational-jdbc` (the default), an init container creates or upgrades the
  PostgreSQL schema from the `schema-vN.sql` files shipped with Polaris, then bootstraps every realm with the root
  principal. Both steps are idempotent and run before each server start. The database itself is provided by the
  operator (`persistence.jdbc.url`, or `persistence.jdbc.existingSecret`).
- **Root principal.** `bootstrap.clientSecret` empty: a secret is generated once and kept in the Secret
  `<release>-polaris-root` (kept when the release is uninstalled, since the database still holds it).
- **Tokens.** The token broker uses one symmetric key shared by all replicas (Secret `<release>-polaris-token-broker`).
- **Sign-in.** An OIDC security profile (`global.security.auth.mode=oidc`) turns on the identity provider's tokens beside
  Polaris principals (authentication type `mixed`), and the Console's OIDC sign-in. Polaris has no LDAP sign-in: with an
  LDAP or Active Directory profile it keeps its own principals.
- **Authorization.** `accessControl.type=ranger` turns on the Ranger plugin embedded in Polaris. The init container
  translates the Ranger files KDPS provides (`ranger-polaris-security.xml`, `ranger-polaris-audit.xml`, the policy
  manager SSL file) into the plugin's `polaris.authorization.ranger.*` properties. With Ranger and OIDC together,
  signed-in users are external principals: the roles in their token go straight to Ranger.
- **Kerberos.** `global.security.kerberos.enabled` labels the server for the KDPS keytab webhook (or mounts a
  pre-provisioned keytab) and mounts `krb5.conf`; the Ranger plugin logs in with the keytab.
- **Database.** Either an existing PostgreSQL (`persistence.jdbc`) or a cluster of the release's own run by the
  CloudNativePG operator (`persistence.cnpg.enabled`, with its PVC size and StorageClass). With
  `persistence.cnpg.keepOnUninstall` (default) the cluster, its volume and its data stay when the release is
  uninstalled, and a release of the same name installed again in the namespace uses them as they are. Delete it with
  `kubectl -n <ns> delete cluster.postgresql.cnpg.io <release>-polaris-db` (its PVCs go with it).
- **Default catalog** (optional, `defaultCatalog.enabled`). A post-install/post-upgrade Job creates an S3 catalog (Ozone's
  S3 gateway or any S3-compatible store) with the given credentials, or updates the credentials of the existing one.
- **Exposure.** One host serves the three components: the server at `/api`, the MCP server at `/mcp` and the Console
  at `/` (its bundle loads its files from the root of its host; Polaris itself only serves `/api`). The host and its
  certificate are `ingress.host` and `ingress.tls.secretName`, or the list shape KDPS writes (`ingress.hosts[0].host`,
  `ingress.tls[0].secretName`). `ingress.consoleHost` gives the Console a host of its own instead. On OpenShift,
  `route.enabled` emits Routes.

## Minimal install

```sh
helm install lake oci://registry.clemlab.com/clemlabprojects/charts/polaris \
  --set persistence.jdbc.url=jdbc:postgresql://postgres:5432/polaris \
  --set persistence.jdbc.password=... \
  --set ingress.enabled=true --set ingress.host=polaris.example.com --set ingress.tls.secretName=polaris-tls
```

The root principal's secret:

```sh
kubectl get secret lake-polaris-root -o jsonpath='{.data.client-secret}' | base64 -d
```

## Notes

- The catalog's S3 credentials are catalog properties: any principal allowed to read the catalog's definition (the
  root principal, and the MCP server when it uses it) can read them. Give the MCP server its own principal with
  `mcp.credentials.existingSecret` when it is exposed to users.
- `in-memory` persistence loses catalogs, principals and grants at every restart: for trials only.
