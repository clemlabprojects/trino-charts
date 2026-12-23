{{/*
Expand the name of the chart.
*/}}
{{- define "openmetadata.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "openmetadata.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{- define "openmetadata.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "openmetadata.labels" -}}
helm.sh/chart: {{ include "openmetadata.chart" . }}
{{ include "openmetadata.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: openmetadata
{{- /* commonLabels: such as those KDPS finds a release applied from Git by, Argo CD replacing
       app.kubernetes.io/instance with the name of its own Application. */}}
{{- with .Values.commonLabels }}
{{ tpl (toYaml .) $ }}
{{- end }}
{{- end }}

{{- define "openmetadata.selectorLabels" -}}
app.kubernetes.io/name: {{ include "openmetadata.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "openmetadata.ingestionLabels" -}}
helm.sh/chart: {{ include "openmetadata.chart" . }}
app.kubernetes.io/name: {{ include "openmetadata.name" . }}-ingestion
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: ingestion
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: openmetadata
{{- end }}

{{/*
Labels of the administrator password Job: its own name, so the server's Service never selects its pod, and the
release's instance label, which admits it to the bundled PostgreSQL when its NetworkPolicy is limited to the release.
*/}}
{{- define "openmetadata.adminPasswordLabels" -}}
helm.sh/chart: {{ include "openmetadata.chart" . }}
app.kubernetes.io/name: {{ include "openmetadata.name" . }}-admin-password
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: admin-password
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: openmetadata
{{- end }}

{{- define "openmetadata.ingestionSelectorLabels" -}}
app.kubernetes.io/name: {{ include "openmetadata.name" . }}-ingestion
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
ServiceAccount name
*/}}
{{- define "openmetadata.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "openmetadata.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{- define "openmetadata.ingestionServiceAccountName" -}}
{{- if .Values.ingestion.serviceAccount.create }}
{{- default (printf "%s-ingestion" (include "openmetadata.fullname" .)) .Values.ingestion.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.ingestion.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Resolve image with registry override support.
Usage: {{ include "openmetadata.resolveImage" (dict "root" . "image" .Values.image) }}
*/}}
{{- define "openmetadata.resolveImage" -}}
{{- $root := .root }}
{{- $img  := .image }}
{{- $registry := $root.Values.global.imageRegistry }}
{{- if $img.registry }}
  {{- $src := $img.registry }}
  {{- if $root.Values.global.registryOverrides }}
    {{- $override := index $root.Values.global.registryOverrides $src }}
    {{- if $override }}
      {{- $registry = $override }}
    {{- else }}
      {{- $registry = $src }}
    {{- end }}
  {{- else }}
    {{- $registry = $src }}
  {{- end }}
{{- end }}
{{- printf "%s/%s:%s" $registry $img.repository $img.tag }}
{{- end }}

{{/*
Map global.security.auth.mode to the OpenMetadata AUTHENTICATION_PROVIDER env value.
Accepts "oidc", "ldap", "none", "no-auth", or "basic".
OpenMetadata 1.12+ removed the "no-auth" provider; "basic" is the equivalent default.
*/}}
{{- define "openmetadata.authProvider" -}}
{{- $mode := include "openmetadata.authMode" . -}}
{{- if eq $mode "oidc" -}}custom-oidc
{{- else if eq $mode "ldap" -}}ldap
{{- else -}}basic
{{- end }}
{{- end }}

{{/*
How OpenMetadata signs users in with OIDC: "confidential" (the server runs the code flow with the client secret) when
global.security.auth.oidc.clientType says so, else "public" (the browser runs it).
*/}}
{{- define "openmetadata.oidcClientType" -}}
{{- $t := .Values.global.security.auth.oidc.clientType | default "public" | toString | lower -}}
{{- if not (has $t (list "public" "confidential")) -}}{{- fail (printf "global.security.auth.oidc.clientType is %q: public or confidential" $t) -}}{{- end -}}
{{- $t -}}
{{- end }}

{{/*
global.security.auth.mode as the templates test it: lower case, and "ad" (an Active Directory security profile) is
LDAP for OpenMetadata.
*/}}
{{- define "openmetadata.authMode" -}}
{{- $mode := .Values.global.security.auth.mode | default "no-auth" | toString | lower -}}
{{- if eq $mode "ad" -}}ldap{{- else -}}{{ $mode }}{{- end -}}
{{- end }}

{{/*
The LDAP settings OpenMetadata runs with, as YAML (read it with fromYaml). The chart's own values win
(ldap.host, port, isSsl, userBaseDn, groupBaseDn); what they leave empty comes from the values every KDPS chart gets
from a security profile: ldap.url, ldap.baseDn, ldap.userSearchBase, ldap.groupSearchBase, and for an Active Directory
profile (mode "ad", or an ad.url with no LDAP address) ad.url, ad.baseDn, ad.bindDn, ad.bindPassword.
*/}}
{{- define "openmetadata.ldap" -}}
{{- $auth := .Values.global.security.auth -}}
{{- $l := $auth.ldap | default dict -}}
{{- $ad := $auth.ad | default dict -}}
{{- $isAd := or (eq (lower (toString $auth.mode)) "ad") (and (not $l.host) (not $l.url) (not (empty $ad.url))) -}}
{{- $url := ternary $ad.url $l.url $isAd | default "" | toString | trim -}}
{{- /* a profile may list several servers: the first one */ -}}
{{- $url = regexFind "^[^ ,]+" $url -}}
{{- $ssl := hasPrefix "ldaps://" (lower $url) -}}
{{- $hostPort := regexReplaceAll "^[a-zA-Z]+://" $url "" | trimSuffix "/" -}}
{{- $host := $l.host | default (regexReplaceAll ":[0-9]+$" $hostPort "") -}}
{{- $urlPort := regexFind "[0-9]+$" (regexFind ":[0-9]+$" $hostPort) -}}
{{- $port := ternary $l.port ($urlPort | default (ternary "636" "389" $ssl)) (not (empty $l.host)) -}}
{{- $base := ternary $ad.baseDn $l.baseDn $isAd | default "" -}}
{{- $userBase := $l.userBaseDn | default $l.userSearchBase | default $base -}}
{{- $userAttr := $l.usernameAttribute | default "uid" -}}
{{- $groupValue := $l.groupAttributeValue | default "groupOfNames" -}}
host: {{ $host | quote }}
port: {{ $port | toString | quote }}
isSsl: {{ or (and (kindIs "bool" $l.isSsl) $l.isSsl) (eq (toString $l.isSsl) "true") (and (empty $l.host) $ssl) }}
userBaseDn: {{ $userBase | quote }}
groupBaseDn: {{ $l.groupBaseDn | default $l.groupSearchBase | default $userBase | quote }}
bindDn: {{ ternary ($ad.bindDn | default $l.bindDn) $l.bindDn $isAd | default "" | quote }}
bindPassword: {{ ternary ($ad.bindPassword | default $l.bindPassword) $l.bindPassword $isAd | default "" | quote }}
mailAttribute: {{ $l.mailAttribute | default "mail" | quote }}
{{- /* the chart defaults are a plain LDAP directory's: Active Directory names them otherwise */}}
usernameAttribute: {{ ternary "sAMAccountName" $userAttr (and $isAd (eq $userAttr "uid")) | quote }}
allAttribute: {{ $l.allAttribute | default "*" | quote }}
groupAttribute: {{ $l.groupAttribute | default "objectClass" | quote }}
groupAttributeValue: {{ ternary "group" $groupValue (and $isAd (eq $groupValue "groupOfNames")) | quote }}
groupMemberAttribute: {{ $l.groupMemberAttribute | default "member" | quote }}
{{- end }}

{{/*
Resolve database host — either the postgresql subchart service or the external DB host.
*/}}
{{- define "openmetadata.dbHost" -}}
{{- if .Values.postgresql.enabled -}}
{{- printf "%s-postgresql" .Release.Name -}}
{{- else -}}
{{- required "externalDatabase.host is required when postgresql.enabled=false" .Values.externalDatabase.host -}}
{{- end }}
{{- end }}

{{/*
Resolve OpenSearch host.
The official opensearch-project chart names the service <clusterName>-<nodeGroup>.
*/}}
{{- define "openmetadata.opensearchHost" -}}
{{- if .Values.opensearch.enabled -}}
{{- $cluster := .Values.opensearch.clusterName | default "opensearch-cluster" -}}
{{- $group   := .Values.opensearch.nodeGroup   | default "master" -}}
{{- printf "%s-%s" $cluster $group -}}
{{- else -}}
{{- required "externalSearch.host is required when opensearch.enabled=false" .Values.externalSearch.host -}}
{{- end }}
{{- end }}

{{/*
Resolve OpenSearch port and scheme. Like opensearchHost, these MUST switch to the
externalSearch.* values when the bundled subchart is disabled — otherwise an external
OpenSearch on a non-9200 port or HTTPS is silently probed/queried on the wrong
port/scheme (the bundled defaults).
*/}}
{{- define "openmetadata.opensearchPort" -}}
{{- if .Values.opensearch.enabled -}}
{{- .Values.openmetadata.config.elasticsearch.port -}}
{{- else -}}
{{- .Values.externalSearch.port | default 9200 -}}
{{- end -}}
{{- end }}
{{- define "openmetadata.opensearchScheme" -}}
{{- if .Values.opensearch.enabled -}}
{{- .Values.openmetadata.config.elasticsearch.scheme -}}
{{- else -}}
{{- .Values.externalSearch.scheme | default "http" -}}
{{- end -}}
{{- end }}

{{/*
Normalise imagePullSecrets: accepts both string entries and {name:...} objects,
as KDPS injects them as plain strings while Kubernetes requires {name:...} objects.
*/}}
{{- define "openmetadata.imagePullSecrets" -}}
{{- $list := list -}}
{{- range (default (list) .Values.global.imagePullSecrets) }}
  {{- if kindIs "string" . -}}
    {{- $list = append $list (dict "name" .) -}}
  {{- else -}}
    {{- $list = append $list . -}}
  {{- end -}}
{{- end -}}
{{- range (default (list) .Values.imagePullSecrets) }}
  {{- if kindIs "string" . -}}
    {{- $list = append $list (dict "name" .) -}}
  {{- else -}}
    {{- $list = append $list . -}}
  {{- end -}}
{{- end -}}
{{- if gt (len $list) 0 -}}
{{- toYaml $list | trim -}}
{{- end -}}
{{- end }}

{{/*
Name of the Secret that holds the postgresql password.
When the bundled postgresql subchart is used, read from its generated secret.
*/}}
{{/*
Split comma-separated adminPrincipals entries into a clean JSON array.
Accepts both ["admin,lbakalian"] (KDPS single-string) and ["admin","lbakalian"] forms.
Falls back to global.security.adminUsers if adminPrincipals is empty.
*/}}
{{- define "openmetadata.adminPrincipals" -}}
{{- $list := list -}}
{{- range (default (list) .Values.openmetadata.config.authorization.adminPrincipals) -}}
  {{- range splitList "," . -}}{{- $list = append $list (trim .) -}}{{- end -}}
{{- end -}}
{{- if and (empty $list) .Values.global.security.adminUsers -}}
  {{- range splitList "," .Values.global.security.adminUsers -}}{{- $list = append $list (trim .) -}}{{- end -}}
{{- end -}}
{{- $list | toJson -}}
{{- end }}

{{/*
Name of the Secret that holds the postgresql password: with the bundled postgresql, the Secret its auth.existingSecret
names, else the one the sub-chart creates.
*/}}
{{- define "openmetadata.dbPasswordSecretName" -}}
{{- if .Values.postgresql.enabled -}}
{{- .Values.postgresql.auth.existingSecret | default (printf "%s-postgresql" .Release.Name) -}}
{{- else if .Values.externalDatabase.existingSecret -}}
{{- .Values.externalDatabase.existingSecret -}}
{{- else -}}
{{- include "openmetadata.credentialsSecretName" . -}}
{{- end -}}
{{- end }}

{{- define "openmetadata.dbPasswordSecretKey" -}}
{{- if .Values.postgresql.enabled -}}
{{- ((.Values.postgresql.auth.secretKeys | default dict).userPasswordKey | default "password") -}}
{{- else -}}db-password
{{- end -}}
{{- end }}

{{/*
Name of the credentials Secret.
*/}}
{{- define "openmetadata.credentialsSecretName" -}}
{{- printf "%s-credentials" (include "openmetadata.fullname" .) }}
{{- end }}

{{/*
The Secret the LDAP bind password and the inline OIDC client secret are read from: global.security.auth.existingSecret,
or the credentials Secret.
*/}}
{{- define "openmetadata.authSecretName" -}}
{{- .Values.global.security.auth.existingSecret | default (include "openmetadata.credentialsSecretName" .) -}}
{{- end }}

{{/* The key of the LDAP bind password in that Secret: the keys of an existing Secret are the Trino chart's. */}}
{{- define "openmetadata.bindPasswordKey" -}}
{{- if .Values.global.security.auth.existingSecret -}}bind-password{{- else -}}ldap-bind-password{{- end -}}
{{- end }}

{{/*
Name of the non-sensitive config ConfigMap.
*/}}
{{- define "openmetadata.configMapName" -}}
{{- printf "%s-config" (include "openmetadata.fullname" .) }}
{{- end }}

{{/*
OIDC public key URL — derived from issuerUrl (Keycloak convention).
Can be overridden by setting global.security.auth.oidc.jwksUri.
*/}}
{{- define "openmetadata.oidcPublicKeyUrl" -}}
{{- $oidc := .Values.global.security.auth.oidc }}
{{- if $oidc.jwksUri }}
{{- $oidc.jwksUri }}
{{- else if $oidc.issuerUrl }}
{{- printf "%s/protocol/openid-connect/certs" $oidc.issuerUrl }}
{{- end }}
{{- end }}

{{/*
The OIDC client ID and secret as container environment: of the OpenMetadata server, and of the step that writes the
sign-in settings to the database.
*/}}
{{- define "openmetadata.oidcClientEnv" -}}
{{- $oidc := .Values.global.security.auth.oidc -}}
{{- $mode := include "openmetadata.authMode" . -}}
# ── OIDC client credentials ─────────────────────────────────────
{{- if and (eq $mode "oidc") (not (empty $oidc.secretRef.name)) }}
- name: OIDC_CLIENT_ID
  valueFrom:
    secretKeyRef:
      name: {{ $oidc.secretRef.name }}
      key: {{ $oidc.secretRef.clientIdKey }}
- name: AUTHENTICATION_CLIENT_ID
  valueFrom:
    secretKeyRef:
      name: {{ $oidc.secretRef.name }}
      key: {{ $oidc.secretRef.clientIdKey }}
- name: OIDC_CLIENT_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ $oidc.secretRef.name }}
      key: {{ $oidc.secretRef.clientSecretKey }}
- name: AUTHENTICATION_CLIENT_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ $oidc.secretRef.name }}
      key: {{ $oidc.secretRef.clientSecretKey }}
{{- else if eq $mode "oidc" }}
- name: AUTHENTICATION_CLIENT_ID
  value: {{ $oidc.clientId | quote }}
- name: AUTHENTICATION_CLIENT_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ include "openmetadata.authSecretName" . }}
      key: oidc-client-secret
{{- if eq (include "openmetadata.oidcClientType" .) "confidential" }}
- name: OIDC_CLIENT_ID
  value: {{ $oidc.clientId | quote }}
- name: OIDC_CLIENT_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ include "openmetadata.authSecretName" . }}
      key: oidc-client-secret
{{- end }}
{{- end }}
{{- end }}

{{/*
Java heap options of the OpenMetadata server (OPENMETADATA_HEAP_OPTS). An explicit jvm.maxHeapSize is a fixed heap.
Left empty, the heap is a share of the container memory limit (jvm.maxRAMPercentage, 50 by default), so it follows
the limit when the limit changes. Without a memory limit nothing is set: the image keeps its own 1G.
*/}}
{{- define "openmetadata.heapOpts" -}}
{{- $jvm := .Values.jvm | default dict -}}
{{- $limit := get (get (.Values.resources | default dict) "limits" | default dict) "memory" -}}
{{- if $jvm.maxHeapSize -}}
-Xmx{{ $jvm.maxHeapSize }} -Xms{{ $jvm.maxHeapSize }}
{{- else if $limit -}}
{{- $pct := default 50 $jvm.maxRAMPercentage -}}
-XX:MaxRAMPercentage={{ $pct }} -XX:InitialRAMPercentage={{ $pct }}
{{- end -}}
{{- end -}}

{{/*
Java heap of the bundled OpenSearch, as Java writes it ("2048m"). Takes the OpenSearch values (the `opensearch`
block here, `.Values` inside the OpenSearch chart): jvmHeap.maxHeapSize when given, otherwise jvmHeap.percentage
(50 by default) of the memory limit, otherwise the 512m the OpenSearch chart used to set. OpenSearch wants half
of the pod's memory for the heap, the rest being its file cache.
*/}}
{{- define "openmetadata.opensearchHeap" -}}
{{- $heap := .jvmHeap | default dict -}}
{{- $limit := get (get (.resources | default dict) "limits" | default dict) "memory" | toString -}}
{{- if $heap.maxHeapSize -}}
{{- $heap.maxHeapSize | toString | lower -}}
{{- else if and $limit (ne $limit "<nil>") -}}
{{- $mi := 0.0 -}}
{{- if hasSuffix "Gi" $limit }}{{ $mi = mulf (trimSuffix "Gi" $limit | float64) 1024.0 }}
{{- else if hasSuffix "Mi" $limit }}{{ $mi = trimSuffix "Mi" $limit | float64 }}
{{- else if hasSuffix "Ki" $limit }}{{ $mi = divf (trimSuffix "Ki" $limit | float64) 1024.0 }}
{{- else if hasSuffix "G" $limit }}{{ $mi = divf (mulf (trimSuffix "G" $limit | float64) 1000000000.0) 1048576.0 }}
{{- else if hasSuffix "M" $limit }}{{ $mi = divf (mulf (trimSuffix "M" $limit | float64) 1000000.0) 1048576.0 }}
{{- else }}{{ $mi = divf ($limit | float64) 1048576.0 }}
{{- end -}}
{{- $pct := default 50 $heap.percentage | float64 -}}
{{- printf "%dm" (divf (mulf $mi $pct) 100.0 | floor | int) -}}
{{- else -}}
512m
{{- end -}}
{{- end -}}

{{/* The ConfigMap holding that heap. Its name carries the heap, so OpenSearch restarts when the heap changes. */}}
{{- define "openmetadata.opensearchHeapConfigMap" -}}
{{- printf "%s-opensearch-heap-%s" .release (include "openmetadata.opensearchHeap" .values) -}}
{{- end -}}

{{/*
Airflow UI exposure (airflowIngress). The Airflow of the bundled dependencies chart only: with
dependencies.enabled off there is no Airflow Service to route to.
*/}}
{{- define "openmetadata.airflowIngress.enabled" -}}
{{- if and .Values.airflowIngress.enabled .Values.dependencies.enabled .Values.dependencies.airflow.enabled -}}true{{- end -}}
{{- end }}

{{/*
Hostname of the Airflow UI. airflowIngress.host, else the first OpenMetadata host with "-airflow"
added to its first label (om.example.com -> om-airflow.example.com).
*/}}
{{- define "openmetadata.airflowIngress.host" -}}
{{- if .Values.airflowIngress.host -}}
{{- .Values.airflowIngress.host -}}
{{- else if .Values.ingress.hosts -}}
{{- $parts := splitList "." (first .Values.ingress.hosts).host -}}
{{- prepend (rest $parts) (printf "%s-airflow" (first $parts)) | join "." -}}
{{- end -}}
{{- end }}

{{/*
TLS Secret of the Airflow UI. airflowIngress.tlsSecret, else the Secret of the OpenMetadata ingress:
one certificate that names both hosts.
*/}}
{{- define "openmetadata.airflowIngress.tlsSecret" -}}
{{- if .Values.airflowIngress.tlsSecret -}}
{{- .Values.airflowIngress.tlsSecret -}}
{{- else if .Values.ingress.tls -}}
{{- (first .Values.ingress.tls).secretName -}}
{{- end -}}
{{- end }}
