{{/*
Render the spec section of a PersistentVolumeClaim.
Expects:
- $: the global context
- .pvc: the PVC config map (e.g. $persistence or $pvc)
*/}}
{{- define "common.pvc.spec" -}}
{{- if .accessModes -}}
accessModes:
  {{- toYaml .accessModes | nindent 2 }}
{{- else -}}
accessModes: [{{ default "ReadWriteOnce" .accessMode }}]
{{- end }}
resources:
  requests:
    storage: {{ required "Volume size is required" .size | quote }}
{{- with .storageClass }}
{{- /* "-" is the Helm idiom for an explicit empty class: no dynamic provisioning. */}}
storageClassName: {{ if eq . "-" }}""{{ else }}{{ . }}{{ end }}
{{- end }}
{{- with .selector }}
selector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .volumeName }}
volumeName: {{ . }}
{{- end }}
{{- with .volumeMode }}
volumeMode: {{ . }}
{{- end }}
{{- with .dataSource }}
dataSource:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .dataSourceRef }}
dataSourceRef:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}
