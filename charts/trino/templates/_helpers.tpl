{{/* vim: set filetype=mustache: */}}
{{/*
Expand the name of the chart.
*/}}
{{- define "trino.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "trino.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if hasPrefix .Release.Name $name }}
{{- $name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "trino.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "trino.coordinator" -}}
{{- if .Values.coordinatorNameOverride }}
{{- .Values.coordinatorNameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if hasPrefix .Release.Name $name }}
{{- printf "%s-%s" $name "coordinator" | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s-%s" .Release.Name $name "coordinator" | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{- define "trino.worker" -}}
{{- if .Values.workerNameOverride }}
{{- .Values.workerNameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if hasPrefix .Release.Name $name }}
{{- printf "%s-%s" $name "worker" | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s-%s" .Release.Name $name "worker" | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}


{{- define "trino.catalog" -}}
{{ template "trino.fullname" . }}-catalog
{{- end -}}

{{- define "trino.catalog.coordinator" -}}
{{ template "trino.fullname" . }}-catalog-coordinator
{{- end -}}

{{- define "trino.catalog.worker" -}}
{{ template "trino.fullname" . }}-catalog-worker
{{- end -}}

{{/*
Credentials of the security profile: the LDAP/AD bind password and the inline OIDC client secret. They reach the pods
from a Secret (secretKeyRef) and the configuration files reference them as ${ENV:...}, so that they never sit in a
ConfigMap or a pod spec, where anyone allowed to read ConfigMaps or Deployments in the namespace could read them.
*/}}

{{/* The bind password in effect: the LDAP one, or in AD mode the AD one when no LDAP one is set. */}}
{{- define "trino.auth.bindPassword" -}}
{{- $auth := .Values.global.security.auth | default dict -}}
{{- $mode := lower (default "" $auth.mode) -}}
{{- $password := ($auth.ldap | default dict).bindPassword | default "" -}}
{{- if eq $mode "ad" -}}
{{- $password = default (($auth.ad | default dict).bindPassword | default "") $password -}}
{{- end -}}
{{- if or (eq $mode "ldap") (eq $mode "ad") -}}{{ $password }}{{- end -}}
{{- end -}}

{{/* "true" when the OIDC client is given inline (clientId), with no secretRef naming the client's own Secret. */}}
{{- define "trino.auth.oidcInline" -}}
{{- $auth := .Values.global.security.auth | default dict -}}
{{- $oidc := $auth.oidc | default dict -}}
{{- if and (eq (lower (default "" $auth.mode)) "oidc") (not ($oidc.secretRef | default dict).name) $oidc.clientId -}}true{{- end -}}
{{- end -}}

{{/* The inline OIDC client secret. */}}
{{- define "trino.auth.oidcClientSecret" -}}
{{- if include "trino.auth.oidcInline" . -}}
{{ ((.Values.global.security.auth | default dict).oidc | default dict).clientSecret | default "" }}
{{- end -}}
{{- end -}}

{{/* The Secret holding them: global.security.auth.existingSecret, or <fullname>-auth-credentials (secret-auth-credentials.yaml). */}}
{{- define "trino.auth.credentialsSecretName" -}}
{{- $auth := .Values.global.security.auth | default dict -}}
{{- default (printf "%s-auth-credentials" (include "trino.fullname" .)) $auth.existingSecret -}}
{{- end -}}

{{/* "true" when the pods read a bind password from that Secret. */}}
{{- define "trino.auth.hasBindPassword" -}}
{{- $auth := .Values.global.security.auth | default dict -}}
{{- $mode := lower (default "" $auth.mode) -}}
{{- if and (or (eq $mode "ldap") (eq $mode "ad")) (or (include "trino.auth.bindPassword" .) $auth.existingSecret) -}}true{{- end -}}
{{- end -}}

{{/*
Pod annotation that restarts the coordinator when one of these credentials changes: the pod reads them from the
Secret, so its spec does not change with them. The hash is salted with the internal shared secret (random, kept in
the <fullname>-internal-communication Secret), so that the annotation, which anyone allowed to read Deployments can
see, does not let them test guesses of a weak bind password. Empty while that Secret does not exist yet (first
install, or no cluster to read it from): the annotation then appears with the next upgrade.
*/}}
{{- define "trino.auth.credentialsChecksum" -}}
{{- $data := printf "%s\n%s" (include "trino.auth.bindPassword" .) (include "trino.auth.oidcClientSecret" .) -}}
{{- $existing := lookup "v1" "Secret" .Release.Namespace (printf "%s-internal-communication" (include "trino.fullname" .)) -}}
{{- if and $existing (or (include "trino.auth.hasBindPassword" .) (include "trino.auth.oidcInline" .)) -}}
{{- printf "%s\n%s" (index ($existing.data | default dict) "shared-secret" | default "") $data | sha256sum -}}
{{- end -}}
{{- end -}}

{{/* The property a "key=value" configuration line sets. */}}
{{- define "trino.propertyKey" -}}
{{- trim (first (splitList "=" (toString .))) -}}
{{- end -}}

{{/* Security profile wiring: map global.security.auth.* to Trino config/environment */}}
{{- define "trino.security.env" -}}
{{- $auth := .Values.global.security.auth | default dict -}}
{{- $kdpsOn := eq (((.Values.kdps | default dict).serviceUser | default dict).enabled | toString) "true" -}}
{{- if or $auth.mode $kdpsOn }}
{{- if $auth.mode }}
- name: TRINO_SECURITY_MODE
  value: {{ $auth.mode | quote }}
{{- end }}
{{- /* The internal shared secret is required as soon as ANY authenticator is on — including the
       KDPS service user alone (no global auth mode). */}}
- name: TRINO_INTERNAL_SHARED_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ printf "%s-internal-communication" (include "trino.fullname" .) | quote }}
      key: shared-secret
{{- if $auth.mode }}
{{- if eq $auth.mode "ldap" }}
- name: TRINO_LDAP_URL
  value: {{ $auth.ldap.url | quote }}
- name: TRINO_LDAP_USER_BIND
  value: {{ $auth.ldap.bindDn | quote }}
- name: TRINO_LDAP_USER_DN_TEMPLATE
  value: {{ $auth.ldap.userDnTemplate | quote }}
- name: TRINO_LDAP_BASE_DN
  value: {{ $auth.ldap.baseDn | quote }}
- name: TRINO_LDAP_GROUP_SEARCH_BASE
  value: {{ $auth.ldap.groupSearchBase | quote }}
- name: TRINO_LDAP_GROUP_SEARCH_FILTER
  value: {{ $auth.ldap.groupSearchFilter | quote }}
{{- end }}
{{- if eq $auth.mode "ad" }}
- name: TRINO_AD_URL
  value: {{ $auth.ad.url | quote }}
- name: TRINO_AD_BASE_DN
  value: {{ $auth.ad.baseDn | quote }}
- name: TRINO_AD_BIND_DN
  value: {{ $auth.ad.bindDn | quote }}
- name: TRINO_AD_USER_SEARCH_FILTER
  value: {{ $auth.ad.userSearchFilter | quote }}
- name: TRINO_AD_DOMAIN
  value: {{ $auth.ad.domain | quote }}
{{- end }}
{{- if eq $auth.mode "oidc" }}
{{- $oidc := $auth.oidc | default dict }}
{{- $secretRef := $oidc.secretRef | default dict }}
- name: TRINO_OIDC_ISSUER
  value: {{ $oidc.issuerUrl | quote }}
{{- if $secretRef.name }}
- name: OIDC_CLIENT_ID
  valueFrom:
    secretKeyRef:
      name: {{ $secretRef.name | quote }}
      key: {{ default "client_id" $secretRef.clientIdKey | quote }}
- name: OIDC_CLIENT_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ $secretRef.name | quote }}
      key: {{ default "client_secret" $secretRef.clientSecretKey | quote }}
{{- else }}
- name: OIDC_CLIENT_ID
  value: {{ $oidc.clientId | quote }}
{{- if include "trino.auth.oidcInline" . }}
- name: OIDC_CLIENT_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ include "trino.auth.credentialsSecretName" . | quote }}
      key: oidc-client-secret
{{- end }}
{{- end }}
- name: TRINO_OIDC_SCOPES
  value: {{ default "openid email profile" $oidc.scopes | quote }}
{{- if $oidc.redirectUri }}
- name: TRINO_OIDC_REDIRECT_URI
  value: {{ $oidc.redirectUri | quote }}
{{- end }}
- name: TRINO_OIDC_USER_CLAIM
  value: {{ default "preferred_username" $oidc.userClaim | quote }}
{{- if $oidc.groupsClaim }}
- name: TRINO_OIDC_GROUPS_CLAIM
  value: {{ $oidc.groupsClaim | quote }}
{{- end }}
- name: TRINO_OIDC_SKIP_TLS_VERIFY
  value: {{ $oidc.skipTlsVerify | default false | quote }}
{{- end }}
{{- if include "trino.auth.hasBindPassword" . }}
{{- /* One name for LDAP and AD: password-authenticator.properties reads TRINO_LDAP_PASSWORD. TRINO_AD_BIND_PASSWORD
       is kept in AD mode for files written against earlier chart versions. */}}
- name: TRINO_LDAP_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "trino.auth.credentialsSecretName" . | quote }}
      key: bind-password
{{- if eq $auth.mode "ad" }}
- name: TRINO_AD_BIND_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "trino.auth.credentialsSecretName" . | quote }}
      key: bind-password
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
Common labels
*/}}
{{- define "trino.labels" -}}
helm.sh/chart: {{ include "trino.chart" . }}
{{ include "trino.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- if .Values.commonLabels }}
{{ tpl (toYaml .Values.commonLabels) . }}
{{- end }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "trino.selectorLabels" -}}
app.kubernetes.io/name: {{ include "trino.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create the name of the service account to use
*/}}
{{- define "trino.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "trino.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Return the proper image name
{{ include "trino.image" . }}

Code is inspired from bitnami/common

*/}}
{{/*
Return the proper image name
{{ include "trino.image" (dict "root" . "image" .Values.image) }}
*/}}
{{- define "trino.image" -}}
{{- $globalReg := .root.Values.global.imageRegistry | default "" -}}
{{- $img       := .image -}}
{{- $reg       := $img.registry                      | default "" -}}
{{- $repo      := $img.repository                    | default "" -}}
{{- $tag       := $img.tag                           | default (default "" .root.Chart.AppVersion) -}}
{{- $digest    := $img.digest                        | default "" -}}
{{- $sole      := $img.useRepositoryAsSoleImageReference | default false -}}

{{- /* Logic 1: If useRepositoryAsSoleImageReference is true, just return repository */ -}}
{{- if $sole -}}
  {{- printf "%s" $repo -}}

{{- /* Logic 2: Normal construction */ -}}
{{- else -}}
  
  {{- /* Determine registry prefix: local > global > empty */ -}}
  {{- $prefix := (default $reg $globalReg) -}}
  
  {{- /* Build the base part (registry/repo) */ -}}
  {{- $base := $repo -}}
  {{- if ne $prefix "" -}}
    {{- $base = printf "%s/%s" $prefix $repo -}}
  {{- end -}}

  {{- /* Append tag or digest */ -}}
  {{- if $digest -}}
    {{- printf "%s@%s" $base $digest -}}
  {{- else -}}
    {{- printf "%s:%s" $base (default "latest" $tag) -}}
  {{- end -}}

{{- end -}}
{{- end -}}

{{/*
Return busybox image honoring global registry defaults.
*/}}
{{- define "trino.busybox.image" -}}
{{- $img := dict "registry" (default "" .root.Values.busyboxImage.registry)
                 "repository" (default "busybox" .root.Values.busyboxImage.repository)
                 "tag" (default "1.36" .root.Values.busyboxImage.tag)
                 "digest" (default "" .root.Values.busyboxImage.digest)
                 "useRepositoryAsSoleImageReference" (default false .root.Values.busyboxImage.useRepositoryAsSoleImageReference) -}}
{{- include "trino.image" (dict "root" .root "image" $img) -}}
{{- end -}}

{{/*
Java heap options for jvm.config. Takes a dict: "jvm" (a coordinator.jvm or worker.jvm block) and
"resources" (the same role's resources).
An explicit maxHeapSize is rendered as a fixed -Xmx. Left empty, the heap is a share of the container
memory limit instead, so it follows the limit when the limit changes and leaves the rest for what the JVM
uses outside the heap (code cache, metaspace, thread stacks, direct buffers). A heap as large as the limit
gets the container killed for running out of memory under load, before Java can raise an OutOfMemoryError.
The initial heap defaults to the maximum, as in Trino's own jvm.config.
Without a memory limit, Java would take that share of the node memory instead, in every Trino pod on the
node: the heap then stays at the fixed 8G earlier chart versions used.
*/}}
{{- define "trino.jvm.heapOptions" -}}
{{- $jvm := .jvm -}}
{{- $limits := get (.resources | default dict) "limits" | default dict -}}
{{- if $jvm.maxHeapSize -}}
-Xmx{{ $jvm.maxHeapSize }}
{{- else if get $limits "memory" -}}
{{- $max := default 75 $jvm.maxRAMPercentage -}}
-XX:MaxRAMPercentage={{ $max }}
-XX:InitialRAMPercentage={{ default $max $jvm.initialRAMPercentage }}
{{- else -}}
-Xmx8G
{{- end -}}
{{- end -}}

{{/*
Resources of the chart's own init containers (keystore, Ranger directories, catalog store, Hadoop
configuration overlay). Kubernetes counts init containers when it sets the pod QoS class, so these need
requests equal to limits too for the pod to be Guaranteed.
Takes a dict: "root" (the chart context) and "indent" (the column of the container's keys).
*/}}
{{- define "trino.initContainer.resources" -}}
{{- $indent := int .indent -}}
{{- with .root.Values.initContainerResources }}
{{- printf "resources:\n%s" (toYaml . | indent 2) | nindent $indent }}
{{- end }}
{{- end -}}

{{/*
Create the secret name for the file-based authentication's password file
*/}}
{{- define "trino.passwordSecretName" -}}
{{- if and .Values.auth .Values.auth.passwordAuthSecret }}
{{- .Values.auth.passwordAuthSecret | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if hasPrefix .Release.Name $name }}
{{- printf "%s-%s" $name "password-file" | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s-%s" .Release.Name $name "password-file" | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create the secret name for the group-provider file
*/}}
{{- define "trino.groupsSecretName" -}}
{{- if and .Values.auth .Values.auth.groupsAuthSecret }}
{{- .Values.auth.groupsAuthSecret }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if hasPrefix .Release.Name $name }}
{{- printf "%s-%s" $name "groups-file" | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s-%s" .Release.Name $name "groups-file" | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Returns "true" when Ranger integration should be enabled (based on accessControl.type).
*/}}
{{- define "trino.ranger.enabled" -}}
{{- if eq (default "" .Values.accessControl.type) "ranger" -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{/* Render env list safely, and append Hadoop conf var when requested */}}
{{- define "trino.env" -}}
{{- $base := default (list) .Values.env -}}
{{- $addHadoop := and .Values.hadoopConf.enabled .Values.hadoopConf.setEnv -}}
{{- $addTls := and .Values.global.security.tls.enabled .Values.global.security.tls.truststore.enabled .Values.global.security.tls.truststoreSecret -}}
{{- $tlsEnv := default (dict "pathEnv" "TRUSTSTORE_PATH" "passwordEnv" "TRUSTSTORE_PASSWORD") .Values.global.security.tls.env -}}
{{- if gt (len $base) 0 }}
{{ toYaml $base | nindent 0 }}
{{- end }}
{{- if $addHadoop }}
- name: HADOOP_CONF_DIR
  value: /etc/hadoop/conf
{{- end }}
{{- if $addTls }}
- name: {{ default "TRUSTSTORE_PATH" $tlsEnv.pathEnv | quote }}
  value: {{ ternary "/etc/security/truststore/ca.crt" (default "/etc/security/truststore/truststore.jks" .Values.global.security.tls.mountPath) (eq (default "jks" .Values.global.security.tls.truststore.format | lower) "pem") | quote }}
{{- if ne (default "jks" .Values.global.security.tls.truststore.format | lower) "pem" }}
- name: {{ default "TRUSTSTORE_PASSWORD" $tlsEnv.passwordEnv | quote }}
  valueFrom:
    secretKeyRef:
      name: {{ .Values.global.security.tls.truststoreSecret }}
      key: {{ default "truststore.password" .Values.global.security.tls.truststorePasswordKey }}
{{- end }}
{{- end }}
{{- end }}
{{/* Truststore helpers (mount) */}}
{{- define "trino.truststore.volumeMount" -}}
{{- if and .Values.global.security.tls.enabled .Values.global.security.tls.truststore.enabled .Values.global.security.tls.truststoreSecret }}
- name: truststore
  mountPath: {{ ternary "/etc/security/truststore/ca.crt" (default "/etc/security/truststore/truststore.jks" .Values.global.security.tls.mountPath) (eq (default "jks" .Values.global.security.tls.truststore.format | lower) "pem") | quote }}
  subPath: {{ ternary (default "ca.crt" .Values.global.security.tls.truststore.pemKey) (default "truststore.jks" .Values.global.security.tls.truststoreKey) (eq (default "jks" .Values.global.security.tls.truststore.format | lower) "pem") | quote }}
  readOnly: true
{{- end }}
{{- end }}

{{- define "trino.truststore.volume" -}}
{{- if and .Values.global.security.tls.enabled .Values.global.security.tls.truststore.enabled .Values.global.security.tls.truststoreSecret }}
- name: truststore
  secret:
    secretName: {{ .Values.global.security.tls.truststoreSecret }}
    items:
      - key: {{ ternary (default "ca.crt" .Values.global.security.tls.truststore.pemKey) (default "truststore.jks" .Values.global.security.tls.truststoreKey) (eq (default "jks" .Values.global.security.tls.truststore.format | lower) "pem") }}
        path: {{ ternary (default "ca.crt" .Values.global.security.tls.truststore.pemKey) (default "truststore.jks" .Values.global.security.tls.truststoreKey) (eq (default "jks" .Values.global.security.tls.truststore.format | lower) "pem") }}
{{- end }}
{{- end }}

{{/*
Hadoop LdapGroupsMapping overlay helpers.
When .Values.hadoopConf.groupMapping.enabled is true, an init container
copies the original Hadoop ConfigMap to an emptyDir, then splices LDAP
group-mapping properties into core-site.xml just before </configuration>.
The main container mounts the emptyDir at hadoopConf.mountPath so reads
see the merged config.
*/}}

{{- define "trino.hadoopConf.groupMapping.enabled" -}}
{{- if and .Values.hadoopConf.enabled .Values.hadoopConf.groupMapping.enabled -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{/*
Volumes used when groupMapping overlay is active:
  - hadoop-conf-original : read-only mount of the source ConfigMap
  - hadoop-conf-merged   : emptyDir written by init, mounted by main at mountPath
  - hadoop-ldap-bind-password : Secret containing the LDAP bind password
*/}}
{{- define "trino.hadoopConf.groupMapping.volumes" -}}
{{- if eq (include "trino.hadoopConf.groupMapping.enabled" .) "true" }}
- name: hadoop-conf-original
  configMap:
    name: {{ required "hadoopConf.configMapName is required when groupMapping is enabled" .Values.hadoopConf.configMapName }}
- name: hadoop-conf-merged
  emptyDir: {}
{{- if .Values.hadoopConf.groupMapping.ldap.bindPasswordSecret.name }}
- name: hadoop-ldap-bind-password
  secret:
    secretName: {{ .Values.hadoopConf.groupMapping.ldap.bindPasswordSecret.name }}
    items:
    - key: {{ default "password" .Values.hadoopConf.groupMapping.ldap.bindPasswordSecret.key }}
      path: password
    defaultMode: 0400
{{- end }}
{{- end }}
{{- end -}}

{{/* Main-container mount for the merged Hadoop conf */}}
{{- define "trino.hadoopConf.groupMapping.volumeMounts" -}}
{{- if eq (include "trino.hadoopConf.groupMapping.enabled" .) "true" }}
- name: hadoop-conf-merged
  mountPath: {{ .Values.hadoopConf.mountPath | default "/etc/hadoop/conf" }}
{{- if .Values.hadoopConf.groupMapping.ldap.bindPasswordSecret.name }}
- name: hadoop-ldap-bind-password
  mountPath: /etc/hadoop/ldap-bind
  readOnly: true
{{- end }}
{{- end }}
{{- end -}}

{{/*
Init container that splices LdapGroupsMapping properties into core-site.xml.
Uses busybox + awk (no python/sed needed). Idempotent: if /merged already
has a marked-up core-site.xml, the init container re-runs cleanly because
the emptyDir is fresh on every pod start.
*/}}
{{- define "trino.hadoopConf.groupMapping.initContainer" -}}
{{- if eq (include "trino.hadoopConf.groupMapping.enabled" .) "true" }}
{{- $ldap := .Values.hadoopConf.groupMapping.ldap }}
- name: init-hadoop-conf-overlay
  image: {{ include "trino.busybox.image" (dict "root" .) }}
  imagePullPolicy: {{ default "IfNotPresent" .Values.busyboxImage.pullPolicy }}
  env:
    - name: LDAP_URL
      value: {{ required "hadoopConf.groupMapping.ldap.url is required" $ldap.url | quote }}
    - name: LDAP_BIND_USER
      value: {{ required "hadoopConf.groupMapping.ldap.bindUser is required" $ldap.bindUser | quote }}
    - name: LDAP_BIND_PASSWORD_FILE
      value: "/etc/hadoop/ldap-bind/password"
    - name: LDAP_BASE_DN
      value: {{ required "hadoopConf.groupMapping.ldap.baseDn is required" $ldap.baseDn | quote }}
    - name: LDAP_USER_FILTER
      value: {{ default "(&(objectClass=person)(uid={0}))" $ldap.userSearchFilter | quote }}
    - name: LDAP_GROUP_FILTER
      value: {{ default "(objectClass=posixGroup)" $ldap.groupSearchFilter | quote }}
    - name: LDAP_MEMBER_ATTR
      value: {{ default "member" $ldap.memberAttr | quote }}
    - name: LDAP_GROUP_NAME_ATTR
      value: {{ default "cn" $ldap.groupNameAttr | quote }}
    - name: CACHE_SECS
      value: {{ default 300 $ldap.cacheSeconds | quote }}
    - name: NEGATIVE_CACHE_SECS
      value: {{ default 30 $ldap.negativeCacheSeconds | quote }}
    - name: READ_TIMEOUT_MS
      value: {{ default 10000 $ldap.readTimeoutMs | quote }}
    - name: CONNECT_TIMEOUT_MS
      value: {{ default 5000 $ldap.connectionTimeoutMs | quote }}
  command:
    - sh
    - -c
    - |
      set -eu
      mkdir -p /merged
      # Copy every file from the source ConfigMap (core-site.xml, hdfs-site.xml, ...)
      cp -a /original/. /merged/

      # Build the LdapGroupsMapping XML fragment.
      cat > /tmp/ldap-props.xml <<EOF
      <property><name>hadoop.security.group.mapping</name><value>org.apache.hadoop.security.LdapGroupsMapping</value></property>
      <property><name>hadoop.security.group.mapping.ldap.url</name><value>${LDAP_URL}</value></property>
      <property><name>hadoop.security.group.mapping.ldap.bind.user</name><value>${LDAP_BIND_USER}</value></property>
      <property><name>hadoop.security.group.mapping.ldap.bind.password.file</name><value>${LDAP_BIND_PASSWORD_FILE}</value></property>
      <property><name>hadoop.security.group.mapping.ldap.base</name><value>${LDAP_BASE_DN}</value></property>
      <property><name>hadoop.security.group.mapping.ldap.search.filter.user</name><value>${LDAP_USER_FILTER}</value></property>
      <property><name>hadoop.security.group.mapping.ldap.search.filter.group</name><value>${LDAP_GROUP_FILTER}</value></property>
      <property><name>hadoop.security.group.mapping.ldap.search.attr.member</name><value>${LDAP_MEMBER_ATTR}</value></property>
      <property><name>hadoop.security.group.mapping.ldap.search.attr.group.name</name><value>${LDAP_GROUP_NAME_ATTR}</value></property>
      <property><name>hadoop.security.groups.cache.secs</name><value>${CACHE_SECS}</value></property>
      <property><name>hadoop.security.groups.negative-cache.secs</name><value>${NEGATIVE_CACHE_SECS}</value></property>
      <property><name>hadoop.security.group.mapping.ldap.read.timeout.ms</name><value>${READ_TIMEOUT_MS}</value></property>
      <property><name>hadoop.security.group.mapping.ldap.connection.timeout.ms</name><value>${CONNECT_TIMEOUT_MS}</value></property>
      EOF

      # Splice the fragment in just before </configuration>. awk preserves
      # everything else verbatim; if core-site.xml has no </configuration>
      # tag the original is left in place (so we never produce invalid XML).
      if grep -q '</configuration>' /original/core-site.xml; then
        awk -v props_file=/tmp/ldap-props.xml '
          /<\/configuration>/ {
            while ((getline line < props_file) > 0) print line
            close(props_file)
          }
          { print }
        ' /original/core-site.xml > /merged/core-site.xml
        echo "init-hadoop-conf-overlay: spliced LdapGroupsMapping into core-site.xml"
      else
        echo "init-hadoop-conf-overlay: WARNING - no </configuration> tag found, leaving core-site.xml unmodified"
      fi

      # Sanity: make sure the merged file is non-empty and readable.
      test -s /merged/core-site.xml
      grep -c LdapGroupsMapping /merged/core-site.xml
  volumeMounts:
    - name: hadoop-conf-original
      mountPath: /original
    - name: hadoop-conf-merged
      mountPath: /merged
  {{- if .Values.initContainerResources }}
  {{- include "trino.initContainer.resources" (dict "root" . "indent" 2) }}
  {{- else }}
  resources:
    requests:
      cpu: 10m
      memory: 32Mi
    limits:
      memory: 64Mi
  {{- end }}
{{- end }}
{{- end -}}

{{/* Vault CSI helpers */}}
{{- define "trino.vault.secretProviderClassName" -}}
{{- if and .Values.vault .Values.vault.csi .Values.vault.csi.secretProviderClassName }}
{{- .Values.vault.csi.secretProviderClassName -}}
{{- else -}}
{{- printf "%s-vault" (include "trino.fullname" .) -}}
{{- end -}}
{{- end }}

{{- define "trino.vault.volumeMount" -}}
{{- if and .Values.global.vault.enabled .Values.vault.csi.enabled }}
- name: vault-secrets
  mountPath: {{ default "/vault/secrets" .Values.vault.csi.mountPath | quote }}
  readOnly: {{ default true .Values.vault.csi.readOnly }}
{{- end }}
{{- end }}

{{- define "trino.vault.volume" -}}
{{- if and .Values.global.vault.enabled .Values.vault.csi.enabled }}
- name: vault-secrets
  csi:
    driver: secrets-store.csi.k8s.io
    readOnly: {{ default true .Values.vault.csi.readOnly }}
    volumeAttributes:
      secretProviderClass: {{ include "trino.vault.secretProviderClassName" . | quote }}
{{- end }}
{{- end }}

{{/*
Env for the Polaris (Iceberg REST) principal credential. The KDPS-generated `iceberg` catalog
references ${ENV:POLARIS_CLIENT_ID}:${ENV:POLARIS_CLIENT_SECRET}; this resolves them from
polarisCredential.secretRef, else from the chart-rendered <fullname>-polaris-credential Secret
(inline clientId/clientSecret), and emits nothing when the credential is not configured.
Included on BOTH coordinator and worker (catalogs are loaded on every node).
*/}}
{{- define "trino.polaris.enabled" -}}
{{- $pc := .Values.polarisCredential | default dict -}}
{{- $ref := $pc.secretRef | default dict -}}
{{- if or $ref.name $pc.clientId -}}true{{- end -}}
{{- end -}}

{{- define "trino.polaris.env" -}}
{{- $pc := .Values.polarisCredential | default dict -}}
{{- $ref := $pc.secretRef | default dict -}}
{{- $name := "" -}}
{{- if $ref.name -}}{{- $name = $ref.name -}}
{{- else if $pc.clientId -}}{{- $name = printf "%s-polaris-credential" (include "trino.fullname" .) -}}
{{- end -}}
{{- if $name }}
- name: POLARIS_CLIENT_ID
  valueFrom:
    secretKeyRef:
      name: {{ $name | quote }}
      key: {{ default "client_id" $ref.clientIdKey | quote }}
- name: POLARIS_CLIENT_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ $name | quote }}
      key: {{ default "client_secret" $ref.clientSecretKey | quote }}
{{- end }}
{{- end -}}

{{- define "trino.s3cred.enabled" -}}
{{- $sc := .Values.s3Credential | default dict -}}
{{- $ref := $sc.secretRef | default dict -}}
{{- if or $ref.name $sc.accessKey -}}true{{- end -}}
{{- end -}}

{{- define "trino.s3cred.env" -}}
{{- $sc := .Values.s3Credential | default dict -}}
{{- $ref := $sc.secretRef | default dict -}}
{{- $name := "" -}}
{{- if $ref.name -}}{{- $name = $ref.name -}}
{{- else if $sc.accessKey -}}{{- $name = printf "%s-iceberg-s3-credential" (include "trino.fullname" .) -}}
{{- end -}}
{{- if $name }}
- name: ICEBERG_S3_ACCESS_KEY
  valueFrom:
    secretKeyRef:
      name: {{ $name | quote }}
      key: {{ default "access_key" $ref.accessKeyKey | quote }}
- name: ICEBERG_S3_SECRET_KEY
  valueFrom:
    secretKeyRef:
      name: {{ $name | quote }}
      key: {{ default "secret_key" $ref.secretKeyKey | quote }}
{{- end }}
{{- end -}}

{{/*
The OpenShift Route's TLS termination: empty when the chart writes no Route; edge when Trino serves HTTP; with HTTPS
inside, reencrypt when the Route has an ingress certificate and the CA that signed Trino's certificate (see
trino.route.destinationCA), passthrough otherwise.
*/}}
{{- define "trino.route.termination" -}}
{{- if and .Values.ingress.enabled .Values.route.enabled (.Capabilities.APIVersions.Has "route.openshift.io/v1") -}}
{{- if not .Values.server.config.https.enabled -}}
edge
{{- else if and .Values.ingress.tls (include "trino.route.destinationCA" .) -}}
reencrypt
{{- else -}}
passthrough
{{- end -}}
{{- end -}}
{{- end -}}

{{/* The CA the Route checks Trino's certificate against: route.tls.destinationCACertificate, or the ca.crt of the
HTTPS keystore Secret. */}}
{{- define "trino.route.destinationCA" -}}
{{- if .Values.route.tls.destinationCACertificate -}}
{{- .Values.route.tls.destinationCACertificate | trim -}}
{{- else if .Values.server.config.https.keystore.secretName -}}
{{- $keystore := lookup "v1" "Secret" .Release.Namespace .Values.server.config.https.keystore.secretName -}}
{{- if and $keystore (hasKey ($keystore.data | default dict) "ca.crt") -}}
{{- index $keystore.data "ca.crt" | b64dec | trim -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Whether the coordinator gets a JAAS file for the Ranger audit writers: Ranger access control, and the principal
and keytab the audit writers log in with (ranger.audit.kerberos, set by KDPS on a Kerberized cluster).
*/}}
{{- define "trino.rangerAuditJaas.enabled" -}}
{{- $k := dig "audit" "kerberos" (dict) .Values.ranger -}}
{{- if and (eq .Values.accessControl.type "ranger") $k.principal $k.keytab -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{/*
The namespaces KEDA may run in, which reach the release's Prometheus (prometheus.networkPolicy.kedaNamespaces): where
the KEDA chart installs it, and where OpenShift's Custom Metrics Autoscaler operator does.
*/}}
{{- define "trino.prometheus.kedaNamespaces" -}}
{{- $given := .Values.prometheus.networkPolicy.kedaNamespaces -}}
{{- if $given -}}
{{- toYaml $given -}}
{{- else -}}
{{- toYaml (list "keda" "openshift-keda") -}}
{{- end -}}
{{- end }}

{{/* Address of the release's Prometheus, for a KEDA prometheus trigger (serverAddress). */}}
{{- define "trino.prometheus.serverAddress" -}}
{{- printf "http://%s-prometheus.%s.svc:%v" (include "trino.fullname" .) .Release.Namespace .Values.prometheus.port -}}
{{- end }}
