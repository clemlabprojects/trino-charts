{{/* One Ranger component as a Deployment:
     dict "ctx" . "component" <admin|usersync|tagsync|kms> "c" <component values> "replicas" <n>
          "env" <YAML list of the init container's Secret env> "mainEnv" <YAML env of the main container> "volumes" <YAML> "mounts" <YAML>
          "ports" <YAML> "probes" <YAML> "kerberos" <bool> */}}
{{- define "ranger.deployment" -}}
{{- $ctx := .ctx -}}
{{- $c := .c -}}
{{- $name := include "ranger.componentName" (dict "ctx" $ctx "component" .component) -}}
{{- $krb := $ctx.Values.global.security.kerberos -}}
{{- $tls := $ctx.Values.global.security.tls -}}
{{- $image := include "ranger.image" (dict "ctx" $ctx "repository" $c.image.repository) -}}
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ $name }}
  namespace: {{ $ctx.Release.Namespace }}
  labels:
    {{- include "ranger.labels" $ctx | nindent 4 }}
    app.kubernetes.io/component: {{ .component }}
spec:
  replicas: {{ .replicas | default 1 }}
  # setup.sh of a new pod and the old one must not run against the database at the same time
  strategy:
    type: Recreate
  selector:
    matchLabels:
      {{- include "ranger.selectorLabels" (dict "ctx" $ctx "component" .component) | nindent 6 }}
  template:
    metadata:
      labels:
        {{- include "ranger.selectorLabels" (dict "ctx" $ctx "component" .component) | nindent 8 }}
        {{- with $c.podLabels }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
        {{- if and .kerberos (eq $krb.injectionMode "WEBHOOK") $ctx.Values.global.security.admissionWebhook.injectKeytab.enabled }}
        {{ $ctx.Values.global.security.admissionWebhook.injectKeytab.needsKeytabLabelKey }}: "true"
        {{ $ctx.Values.global.security.admissionWebhook.injectKeytab.serviceLabelKey }}: {{ include "ranger.fullname" $ctx | quote }}
        {{- end }}
      annotations:
        # a changed configuration restarts the pod
        checksum/config: {{ include (print $ctx.Template.BasePath "/configmap.yaml") $ctx | sha256sum }}
        {{- with $c.directoryRevision }}
        # revision of the directory credentials KDPS keeps in a Secret: a new bind password restarts the pod
        ambari.clemlab.com/directory-revision: {{ . | quote }}
        {{- end }}
        {{- with $c.podAnnotations }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
    spec:
      serviceAccountName: {{ include "ranger.serviceAccountName" $ctx }}
      {{- include "ranger.imagePullSecrets" $ctx | nindent 6 }}
      {{- with (include "ranger.podSecurityContext" $ctx) }}
      securityContext:
        {{- . | nindent 8 }}
      {{- end }}
      initContainers:
        - name: prepare-config
          image: {{ $image }}
          imagePullPolicy: {{ $ctx.Values.image.pullPolicy }}
          securityContext:
            {{- toYaml $ctx.Values.containerSecurityContext | nindent 12 }}
          command:
            - python3
            - /etc/ranger-chart/prepare-config.py
            - {{ .component }}
            - /opt/ranger/{{ .component }}/install.properties
            - /etc/ranger-chart
            - /etc/ranger-config/{{ .component }}
          env:
            {{- .env | nindent 12 }}
          volumeMounts:
            - name: chart-config
              mountPath: /etc/ranger-chart
            - name: ranger-config
              mountPath: /etc/ranger-config/{{ .component }}
      containers:
        - name: {{ .component }}
          image: {{ $image }}
          imagePullPolicy: {{ $ctx.Values.image.pullPolicy }}
          securityContext:
            {{- toYaml $ctx.Values.containerSecurityContext | nindent 12 }}
          {{- if or .mainEnv $c.extraEnv }}
          env:
            {{- with .mainEnv }}
            {{- . | nindent 12 }}
            {{- end }}
            {{- with $c.extraEnv }}
            {{- toYaml . | nindent 12 }}
            {{- end }}
          {{- end }}
          {{- with .ports }}
          ports:
            {{- . | nindent 12 }}
          {{- end }}
          {{- with .probes }}
          {{- . | nindent 10 }}
          {{- end }}
          resources:
            {{- toYaml $c.resources | nindent 12 }}
          volumeMounts:
            - name: ranger-config
              mountPath: /etc/ranger-config/{{ .component }}
              readOnly: true
            - name: runtime
              mountPath: /var/lib/ranger
            {{- if .kerberos }}
            {{- if $krb.configMapName }}
            - name: krb5-conf
              mountPath: {{ $krb.mountPath }}
              subPath: {{ $krb.key }}
            {{- end }}
            {{- if eq $krb.injectionMode "PRE_PROVISIONED" }}
            - name: keytab
              mountPath: {{ $krb.keytab.mountPath }}
              readOnly: true
            {{- end }}
            {{- end }}
            {{- if and $tls.enabled $tls.truststoreSecret }}
            - name: truststore
              mountPath: {{ $tls.mountPath }}
              subPath: {{ $tls.truststoreKey }}
              readOnly: true
            {{- end }}
            {{- with .mounts }}
            {{- . | nindent 12 }}
            {{- end }}
      volumes:
        - name: chart-config
          configMap:
            name: {{ include "ranger.fullname" $ctx }}-config
        - name: ranger-config
          emptyDir: {}
        # /etc/ranger, /var/log/ranger, /var/run/ranger of the image (made anew per uid by its entrypoint)
        - name: runtime
          emptyDir: {}
        {{- if .kerberos }}
        {{- if $krb.configMapName }}
        - name: krb5-conf
          configMap:
            name: {{ $krb.configMapName }}
        {{- end }}
        {{- if eq $krb.injectionMode "PRE_PROVISIONED" }}
        - name: keytab
          secret:
            secretName: {{ required "global.security.kerberos.keytab.secretName is required with PRE_PROVISIONED keytabs" $krb.keytab.secretName }}
        {{- end }}
        {{- end }}
        {{- if and $tls.enabled $tls.truststoreSecret }}
        - name: truststore
          secret:
            secretName: {{ $tls.truststoreSecret }}
        {{- end }}
        {{- with .volumes }}
        {{- . | nindent 8 }}
        {{- end }}
      {{- with $c.nodeSelector }}
      nodeSelector:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $c.tolerations }}
      tolerations:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $c.affinity }}
      affinity:
        {{- toYaml . | nindent 8 }}
      {{- end }}
{{- end -}}

{{/* env entry from a Secret: dict "name" <ENV> "secret" <name> "key" <key> */}}
{{- define "ranger.secretEnv" -}}
- name: {{ .name }}
  valueFrom:
    secretKeyRef:
      name: {{ .secret }}
      key: {{ .key }}
{{- end -}}
