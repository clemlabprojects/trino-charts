{{/* Names */}}
{{- define "ranger.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "ranger.fullname" -}}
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

{{/* <fullname>-<component>, kept within 63 characters */}}
{{- define "ranger.componentName" -}}
{{- printf "%s-%s" (include "ranger.fullname" .ctx | trunc (int (sub 62 (len .component))) | trimSuffix "-") .component -}}
{{- end -}}

{{- define "ranger.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "ranger.labels" -}}
helm.sh/chart: {{ include "ranger.chart" . }}
app.kubernetes.io/name: {{ include "ranger.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Selector labels of a component: dict "ctx" . "component" "admin" */}}
{{- define "ranger.selectorLabels" -}}
app.kubernetes.io/name: {{ include "ranger.name" .ctx }}
app.kubernetes.io/instance: {{ .ctx.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{- define "ranger.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "ranger.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{/* Image of a component: dict "ctx" . "repository" "ranger-admin" */}}
{{- define "ranger.image" -}}
{{- $registry := trimSuffix "/" (default "registry.clemlab.com/clemlabprojects" .ctx.Values.global.imageRegistry) -}}
{{- printf "%s/%s:%s" $registry .repository (default .ctx.Chart.AppVersion .ctx.Values.image.tag) -}}
{{- end -}}

{{- define "ranger.imagePullSecrets" -}}
{{- $secrets := concat (default (list) .Values.global.imagePullSecrets) (default (list) .Values.imagePullSecrets) -}}
{{- if $secrets }}
imagePullSecrets:
{{- range $secrets }}
  - name: {{ ternary . (get (ternary (dict) . (kindIs "string" .)) "name") (kindIs "string" .) }}
{{- end }}
{{- end }}
{{- end -}}

{{/* Secrets */}}
{{- define "ranger.passwordsSecretName" -}}
{{- default (printf "%s-passwords" (include "ranger.fullname" .)) .Values.passwords.existingSecret -}}
{{- end -}}

{{/* Keeps a value already in the release's Secret, else the given one, else a new random one:
     dict "ctx" . "secret" <name> "key" <key> "value" <given> */}}
{{- define "ranger.keepOrGenerate" -}}
{{- $existing := lookup "v1" "Secret" .ctx.Release.Namespace .secret -}}
{{- if .value -}}
{{- .value -}}
{{- else if and $existing (hasKey $existing.data .key) -}}
{{- index $existing.data .key | b64dec -}}
{{- else -}}
{{- printf "%s%s9" (randAlphaNum 4 | upper) (randAlphaNum 14 | lower) -}}
{{- end -}}
{{- end -}}

{{/* Databases: dict "ctx" . "p" <persistence values> "suffix" "db" | "kms-db" */}}
{{- define "ranger.cnpg.name" -}}
{{- printf "%s-%s" (include "ranger.fullname" .ctx | trunc 48 | trimSuffix "-") .suffix -}}
{{- end -}}

{{- define "ranger.db.host" -}}
{{- if .p.cnpg.enabled -}}
{{- printf "%s-rw.%s.svc:5432" (include "ranger.cnpg.name" .) .ctx.Release.Namespace -}}
{{- else -}}
{{- required "persistence.jdbc.host is required without CloudNativePG" .p.jdbc.host -}}
{{- end -}}
{{- end -}}

{{- define "ranger.db.name" -}}{{ ternary .p.cnpg.database .p.jdbc.database .p.cnpg.enabled }}{{- end -}}
{{- define "ranger.db.user" -}}{{ ternary .p.cnpg.owner .p.jdbc.username .p.cnpg.enabled }}{{- end -}}

{{/* The Secret and key holding the database password */}}
{{- define "ranger.db.passwordSecret" -}}
{{- if .p.cnpg.enabled -}}
{{- printf "%s-app" (include "ranger.cnpg.name" .) -}}
{{- else if .p.jdbc.existingSecret -}}
{{- .p.jdbc.existingSecret -}}
{{- else -}}
{{- printf "%s-%s-jdbc" (include "ranger.fullname" .ctx) .suffix -}}
{{- end -}}
{{- end -}}
{{- define "ranger.db.passwordKey" -}}{{ ternary "password" .p.jdbc.passwordKey .p.cnpg.enabled }}{{- end -}}

{{/* Addresses */}}
{{- define "ranger.admin.serviceName" -}}{{ include "ranger.componentName" (dict "ctx" . "component" "admin") }}{{- end -}}

{{/* In-cluster URL of Admin, for UserSync, TagSync and KMS */}}
{{- define "ranger.admin.internalUrl" -}}
{{- if .Values.admin.https.enabled -}}
{{- printf "https://%s.%s.svc:%v" (include "ranger.admin.serviceName" .) .Release.Namespace .Values.admin.service.httpsPort -}}
{{- else -}}
{{- printf "http://%s.%s.svc:%v" (include "ranger.admin.serviceName" .) .Release.Namespace .Values.admin.service.httpPort -}}
{{- end -}}
{{- end -}}

{{/* Hostname of Admin: ingress.host, or the first ingress.hosts entry (what KDPS's ingress and certificate steps write) */}}
{{- define "ranger.ingress.host" -}}
{{- if .Values.ingress.host -}}
{{- .Values.ingress.host -}}
{{- else if .Values.ingress.hosts -}}
{{- $h := first .Values.ingress.hosts -}}
{{- ternary $h (get (ternary (dict) $h (kindIs "string" $h)) "host") (kindIs "string" $h) -}}
{{- end -}}
{{- end -}}

{{/* A boolean value that may arrive as text ("true"/"false") from KDPS bindings */}}
{{- define "ranger.true" -}}{{ ternary "true" "false" (eq (toString .) "true") }}{{- end -}}

{{- define "ranger.admin.externalUrl" -}}
{{- if .Values.admin.externalUrl -}}
{{- .Values.admin.externalUrl -}}
{{- else if and (eq (include "ranger.true" .Values.ingress.enabled) "true") (include "ranger.ingress.host" .) -}}
{{- printf "https://%s" (include "ranger.ingress.host" .) -}}
{{- else -}}
{{- include "ranger.admin.internalUrl" . -}}
{{- end -}}
{{- end -}}

{{/* OpenShift: Routes instead of the Ingress (ingress.enabled + route.enabled on a cluster serving route.openshift.io/v1),
     as the Polaris and Trino charts do */}}
{{- define "ranger.route.enabled" -}}
{{- ternary "true" "false" (and (eq (include "ranger.true" .Values.ingress.enabled) "true") (ne (toString .Values.route.enabled) "false") (.Capabilities.APIVersions.Has "route.openshift.io/v1")) -}}
{{- end -}}

{{/* Kerberos (outbound only: Admin reading audit from a Kerberized Solr) */}}
{{- define "ranger.audit.enabled" -}}{{ include "ranger.true" .Values.admin.audit.enabled }}{{- end -}}
{{- define "ranger.kerberos.enabled" -}}{{ ternary "true" "false" (and (eq (include "ranger.true" .Values.global.security.kerberos.enabled) "true") (eq (include "ranger.audit.enabled" .) "true") (eq (include "ranger.true" .Values.admin.audit.solr.kerberos) "true")) }}{{- end -}}
{{- define "ranger.keytabPath" -}}
{{- printf "%s/%s" .Values.global.security.kerberos.keytab.mountPath .Values.global.security.kerberos.keytab.secretDataKey -}}
{{- end -}}

{{/* Pod security context: OpenShift picks its own uid, plain Kubernetes runs the image's (10000) */}}
{{- define "ranger.podSecurityContext" -}}
{{- if .Values.podSecurityContext -}}
{{ toYaml .Values.podSecurityContext }}
{{- else if not (.Capabilities.APIVersions.Has "route.openshift.io/v1") -}}
runAsUser: 10000
runAsGroup: 0
fsGroup: 0
{{- end -}}
{{- end -}}

{{/* A credential given inline (kept in <fullname>-credentials under key) or as a Secret reference:
     dict "ctx" . "ref" <{name,key}> "key" <key in the credentials Secret>. Prints "name: <secret>\nkey: <key>". */}}
{{- define "ranger.credentialRef" -}}
{{- if .ref.name -}}
name: {{ .ref.name }}
key: {{ .ref.key }}
{{- else -}}
name: {{ include "ranger.fullname" .ctx }}-credentials
key: {{ .key }}
{{- end -}}
{{- end -}}
