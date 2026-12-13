{{/* Names */}}
{{- define "polaris.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "polaris.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "polaris.console.fullname" -}}{{ include "polaris.fullname" . | trunc 55 | trimSuffix "-" }}-console{{- end -}}
{{- define "polaris.mcp.fullname" -}}{{ include "polaris.fullname" . | trunc 59 | trimSuffix "-" }}-mcp{{- end -}}

{{- define "polaris.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "polaris.labels" -}}
helm.sh/chart: {{ include "polaris.chart" . }}
app.kubernetes.io/name: {{ include "polaris.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Selector labels of one component: (list $ "server") */}}
{{- define "polaris.selectorLabels" -}}
{{- $ := index . 0 -}}
app.kubernetes.io/name: {{ include "polaris.name" $ }}
app.kubernetes.io/instance: {{ $.Release.Name }}
app.kubernetes.io/component: {{ index . 1 }}
{{- end -}}

{{- define "polaris.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "polaris.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{/* Image reference: (list $ .Values.image) */}}
{{- define "polaris.image" -}}
{{- $ := index . 0 -}}
{{- $img := index . 1 -}}
{{- $repo := $img.repository -}}
{{- if and $.Values.global.imageRegistry (not (contains "/" $repo)) -}}
{{- $repo = printf "%s/%s" (trimSuffix "/" $.Values.global.imageRegistry) $repo -}}
{{- end -}}
{{- printf "%s:%s" $repo (default $.Chart.AppVersion $img.tag) -}}
{{- end -}}

{{- define "polaris.imagePullSecrets" -}}
{{- $secrets := concat (default (list) .Values.global.imagePullSecrets) (default (list) .Values.imagePullSecrets) -}}
{{- if $secrets }}
imagePullSecrets:
{{- range $secrets }}
{{- if kindIs "string" . }}
  - name: {{ . }}
{{- else }}
  - {{ toYaml . | nindent 4 | trim }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{/* Security profile */}}
{{- define "polaris.authMode" -}}
{{- lower (toString (dig "security" "auth" "mode" "none" (.Values.global | default dict))) -}}
{{- end -}}

{{- define "polaris.oidc.enabled" -}}
{{- if or (eq (include "polaris.authMode" .) "oidc") (eq (include "polaris.authMode" .) "oauth") -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{- define "polaris.ranger.enabled" -}}
{{- if eq (default "internal" .Values.accessControl.type) "ranger" -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{- define "polaris.kerberos.enabled" -}}
{{- if dig "security" "kerberos" "enabled" false (.Values.global | default dict) -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{- define "polaris.keytabPath" -}}
{{- $k := .Values.global.security.kerberos.keytab -}}
{{- printf "%s/%s" (trimSuffix "/" (default "/etc/security/keytabs" $k.mountPath)) (default "service.keytab" $k.secretDataKey) -}}
{{- end -}}

{{/* Secrets */}}
{{- define "polaris.rootSecretName" -}}
{{- default (printf "%s-root" (include "polaris.fullname" .)) .Values.bootstrap.existingSecret -}}
{{- end -}}

{{- define "polaris.jdbcSecretName" -}}
{{- default (printf "%s-jdbc" (include "polaris.fullname" .)) .Values.persistence.jdbc.existingSecret -}}
{{- end -}}

{{- define "polaris.tokenBrokerSecretName" -}}
{{- default (printf "%s-token-broker" (include "polaris.fullname" .)) .Values.server.tokenBroker.existingSecret -}}
{{- end -}}

{{- define "polaris.oidcSecretName" -}}
{{- $o := .Values.global.security.auth.oidc -}}
{{- if $o.secretRef.name -}}{{- $o.secretRef.name -}}
{{- else if .Values.global.security.auth.existingSecret -}}{{- .Values.global.security.auth.existingSecret -}}
{{- else -}}{{- printf "%s-auth-credentials" (include "polaris.fullname" .) -}}{{- end -}}
{{- end -}}

{{- define "polaris.oidcSecretKey" -}}
{{- $o := .Values.global.security.auth.oidc -}}
{{- if $o.secretRef.name -}}{{- default "client_secret" $o.secretRef.clientSecretKey -}}{{- else -}}oidc-client-secret{{- end -}}
{{- end -}}

{{- define "polaris.oidc.clientId" -}}
{{- $o := .Values.global.security.auth.oidc -}}
{{- default (printf "%s-%s" .Release.Name .Release.Namespace) $o.clientId -}}
{{- end -}}

{{- define "polaris.s3SecretName" -}}
{{- default (printf "%s-catalog-s3" (include "polaris.fullname" .)) .Values.defaultCatalog.s3.existingSecret -}}
{{- end -}}

{{- define "polaris.mcpSecretName" -}}
{{- default (include "polaris.rootSecretName" .) .Values.mcp.credentials.existingSecret -}}
{{- end -}}

{{/* Keep a generated value across upgrades: (list $ secretName key length) */}}
{{- define "polaris.keepOrGenerate" -}}
{{- $ := index . 0 -}}
{{- $existing := lookup "v1" "Secret" $.Release.Namespace (index . 1) -}}
{{- if and $existing (hasKey ($existing.data | default dict) (index . 2)) -}}
{{- index $existing.data (index . 2) | b64dec -}}
{{- else -}}
{{- randAlphaNum (index . 3) -}}
{{- end -}}
{{- end -}}

{{/* JDBC settings for the server and the admin tool */}}
{{- define "polaris.cnpg.name" -}}{{ printf "%s-db" (include "polaris.fullname" .) | trunc 50 | trimSuffix "-" }}{{- end -}}

{{- define "polaris.jdbcEnv" -}}
{{- if .Values.persistence.cnpg.enabled -}}
{{- $c := .Values.persistence.cnpg -}}
{{- $name := include "polaris.cnpg.name" . -}}
- name: QUARKUS_DATASOURCE_JDBC_URL
  value: {{ printf "jdbc:postgresql://%s-rw.%s.svc:5432/%s" $name .Release.Namespace $c.database | quote }}
- name: QUARKUS_DATASOURCE_USERNAME
  valueFrom:
    secretKeyRef:
      name: {{ $name }}-app
      key: username
- name: QUARKUS_DATASOURCE_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ $name }}-app
      key: password
{{- else -}}
{{- $j := .Values.persistence.jdbc -}}
- name: QUARKUS_DATASOURCE_JDBC_URL
  valueFrom:
    secretKeyRef:
      name: {{ include "polaris.jdbcSecretName" . }}
      key: {{ $j.urlKey }}
- name: QUARKUS_DATASOURCE_USERNAME
  valueFrom:
    secretKeyRef:
      name: {{ include "polaris.jdbcSecretName" . }}
      key: {{ $j.usernameKey }}
- name: QUARKUS_DATASOURCE_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "polaris.jdbcSecretName" . }}
      key: {{ $j.passwordKey }}
{{- end -}}
{{- end -}}

{{/* Server endpoint, seen from inside the cluster */}}
{{- define "polaris.server.scheme" -}}{{ ternary "https" "http" .Values.server.https.enabled }}{{- end -}}
{{- define "polaris.server.port" -}}{{ ternary .Values.server.https.port .Values.server.service.port .Values.server.https.enabled }}{{- end -}}
{{- define "polaris.server.internalUrl" -}}
{{- printf "%s://%s.%s.svc:%v" (include "polaris.server.scheme" .) (include "polaris.fullname" .) .Release.Namespace (include "polaris.server.port" .) -}}
{{- end -}}

{{/* CA of the server's HTTPS certificate (ca.crt of the keystore Secret), for in-cluster clients. */}}
{{- define "polaris.server.caVolume" -}}
{{- if and .Values.server.https.enabled .Values.server.https.keystore.secretName }}
- name: server-ca
  secret:
    secretName: {{ .Values.server.https.keystore.secretName }}
    optional: true
    items:
      - key: ca.crt
        path: ca.crt
{{- end }}
{{- end -}}

{{/* Trust bundle (same keys as the Trino chart) */}}
{{- define "polaris.truststore.enabled" -}}
{{- $t := .Values.global.security.tls -}}
{{- if and $t.enabled $t.truststore.enabled $t.truststoreSecret -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{- define "polaris.truststore.isPem" -}}
{{- if eq (lower (default "jks" .Values.global.security.tls.truststore.format)) "pem" -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{- define "polaris.truststore.volume" -}}
{{- if eq (include "polaris.truststore.enabled" .) "true" }}
{{- $t := .Values.global.security.tls }}
{{- $key := ternary (default "ca.crt" $t.truststore.pemKey) (default "truststore.jks" $t.truststoreKey) (eq (include "polaris.truststore.isPem" .) "true") }}
- name: truststore
  secret:
    secretName: {{ $t.truststoreSecret }}
    items:
      - key: {{ $key }}
        path: {{ ternary "ca.crt" "truststore.jks" (eq (include "polaris.truststore.isPem" .) "true") }}
{{- end }}
{{- end -}}

{{/* Route (OpenShift) */}}
{{- define "polaris.route.enabled" -}}
{{- if and .Values.ingress.enabled .Values.route.enabled (.Capabilities.APIVersions.Has "route.openshift.io/v1") -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{- define "polaris.route.destinationCA" -}}
{{- if .Values.route.tls.destinationCACertificate -}}
{{- .Values.route.tls.destinationCACertificate | trim -}}
{{- else if .Values.server.https.keystore.secretName -}}
{{- $keystore := lookup "v1" "Secret" .Release.Namespace .Values.server.https.keystore.secretName -}}
{{- if and $keystore (hasKey ($keystore.data | default dict) "ca.crt") -}}
{{- index $keystore.data "ca.crt" | b64dec | trim -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "polaris.route.termination" -}}
{{- if not .Values.server.https.enabled -}}edge
{{- else if and (include "polaris.ingress.tlsSecret" .) (include "polaris.route.destinationCA" .) -}}reencrypt
{{- else -}}passthrough{{- end -}}
{{- end -}}

{{/*
Exposure. KDPS writes the host and the certificate in the shape every KDPS chart takes
(ingress.hosts[0].host, ingress.tls[0].secretName); ingress.host and ingress.tls.secretName are the
short forms for a plain helm install.
*/}}
{{- define "polaris.ingress.host" -}}
{{- if .Values.ingress.host -}}{{- .Values.ingress.host -}}
{{- else if .Values.ingress.hosts -}}
{{- $first := first .Values.ingress.hosts -}}
{{- if kindIs "map" $first -}}{{- $first.host -}}{{- else -}}{{- $first -}}{{- end -}}
{{- end -}}
{{- end -}}

{{- define "polaris.ingress.tlsSecret" -}}
{{- $tls := .Values.ingress.tls -}}
{{- if kindIs "map" $tls -}}{{- $tls.secretName | default "" -}}
{{- else if $tls -}}{{- (first $tls).secretName | default "" -}}{{- end -}}
{{- end -}}

{{/* The Console's host: its own (ingress.consoleHost), otherwise the main host, where it takes / and the server /api. */}}
{{- define "polaris.ingress.consoleHost" -}}
{{- default (include "polaris.ingress.host" .) .Values.ingress.consoleHost -}}
{{- end -}}

{{- define "polaris.ingress.consoleOwnHost" -}}
{{- $own := .Values.ingress.consoleHost -}}
{{- if and $own (ne $own (include "polaris.ingress.host" .)) -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{- define "polaris.ingress.consoleTlsSecret" -}}
{{- default (include "polaris.ingress.tlsSecret" .) .Values.ingress.consoleTlsSecretName -}}
{{- end -}}

{{/* The path the server is exposed at: /api when the Console shares its host (everything else is the Console's), else /. */}}
{{- define "polaris.ingress.serverPath" -}}
{{- if and .Values.console.enabled (ne (include "polaris.ingress.consoleOwnHost" .) "true") -}}/api{{- else -}}/{{- end -}}
{{- end -}}

{{/* Console settings */}}
{{- define "polaris.console.apiUrl" -}}
{{- if .Values.console.apiUrl -}}{{- .Values.console.apiUrl -}}
{{- else if and .Values.ingress.enabled (include "polaris.ingress.host" .) -}}{{- printf "https://%s" (include "polaris.ingress.host" .) -}}
{{- else -}}{{- include "polaris.server.internalUrl" . -}}{{- end -}}
{{- end -}}

{{- define "polaris.console.oidc.enabled" -}}
{{- $v := toString .Values.console.oidc.enabled -}}
{{- if eq $v "true" -}}true
{{- else if eq $v "false" -}}false
{{- else -}}{{- include "polaris.oidc.enabled" . -}}{{- end -}}
{{- end -}}

{{/* Origins allowed to call the API from a browser */}}
{{- define "polaris.cors.origins" -}}
{{- $origins := list -}}
{{- range .Values.server.cors.allowedOrigins }}{{- $origins = append $origins . -}}{{- end -}}
{{- if and .Values.console.enabled .Values.ingress.enabled (eq (include "polaris.ingress.consoleOwnHost" .) "true") -}}
{{- $origins = append $origins (printf "https://%s" .Values.ingress.consoleHost) -}}
{{- end -}}
{{- join "," (uniq $origins) -}}
{{- end -}}

{{/*
Pod security context of the server. Its image names its user (USER polaris) rather than its UID, which Kubernetes cannot
check against runAsNonRoot: off OpenShift the server runs as that user's UID (10000, group 10001), while OpenShift assigns
a UID of the project's range itself. podSecurityContext wins.
*/}}
{{- define "polaris.server.podSecurityContext" -}}
{{- $ctx := dict -}}
{{- if not (.Capabilities.APIVersions.Has "security.openshift.io/v1") -}}
{{- $ctx = dict "runAsUser" 10000 "runAsGroup" 10001 "fsGroup" 10001 -}}
{{- end -}}
{{- toYaml (mergeOverwrite $ctx (deepCopy (default (dict) .Values.podSecurityContext))) -}}
{{- end -}}
