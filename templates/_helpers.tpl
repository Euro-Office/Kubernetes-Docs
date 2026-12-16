{{/*
Check the DB type
*/}}
{{- define "ds.db.type" -}}
{{- $dbType := .Values.connections.dbType -}}
{{- $possibleTypes := list "postgres" "mysql" "mariadb" "oracle" "mssql" "dameng" -}}
{{- if has $dbType $possibleTypes }}
    {{- $dbType -}}
{{- else -}}
    {{- fail "You have specified an unsupported DB type!" -}}
{{- end -}}
{{- end -}}

{{/*
Effective editor data storage mode: docservice.editorDataStorage, or memory when it is empty.
The only place that applies this default.
*/}}
{{- define "ds.editor.dataStorage" -}}
{{- default "memory" .Values.docservice.editorDataStorage -}}
{{- end -}}

{{/*
Effective editor statistics storage mode: docservice.editorStatStorage, or the effective data storage mode
when it is empty. The only place that applies this default.
*/}}
{{- define "ds.editor.statStorage" -}}
{{- default (include "ds.editor.dataStorage" .) .Values.docservice.editorStatStorage -}}
{{- end -}}

{{/*
Parse a boolean flag. Call with (dict "value" <value> "name" "<connections.x>"). Returns "true" or an empty
string. Mirrors build/scripts/lib/bool.sh of DocumentServer, which reads the same settings in the entrypoint:
true/yes/y/on/1 and false/no/n/off/0, case-insensitive, surrounding whitespace ignored. A real boolean, nil
and an empty string are accepted too (empty means unset, that is false). Any other value fails, so that for
example the string "false" is never taken as true.
*/}}
{{- define "ds.bool" -}}
{{- $value := .value -}}
{{- if kindIs "bool" $value -}}
  {{- if $value -}}true{{- end -}}
{{- else if not (kindIs "invalid" $value) -}}
  {{- $text := lower (trim (toString $value)) -}}
  {{- if has $text (list "true" "yes" "y" "on" "1") -}}
    true
  {{- else if and (ne $text "") (not (has $text (list "false" "no" "n" "off" "0"))) -}}
    {{- fail (printf "%s must be a boolean (true/false), got %q." .name $text) -}}
  {{- end -}}
{{- end -}}
{{- end -}}

{{/* The Redis flags, parsed with ds.bool: "true" or an empty string. */}}
{{- define "ds.redis.tls" -}}{{- include "ds.bool" (dict "value" .Values.connections.redisTLS "name" "connections.redisTLS") -}}{{- end -}}
{{- define "ds.redis.sentinel.tls" -}}{{- include "ds.bool" (dict "value" .Values.connections.redisSentinelTLS "name" "connections.redisSentinelTLS") -}}{{- end -}}
{{- define "ds.redis.noPass" -}}{{- include "ds.bool" (dict "value" .Values.connections.redisNoPass "name" "connections.redisNoPass") -}}{{- end -}}
{{- define "ds.redis.sentinel.noPass" -}}{{- include "ds.bool" (dict "value" .Values.connections.redisSentinelNoPass "name" "connections.redisSentinelNoPass") -}}{{- end -}}

{{/*
Whether DocService uses Redis: true when editor data or editor statistics storage is a Redis mode
(standalone, sentinel or cluster).
*/}}
{{- define "ds.redis.enabled" -}}
{{- $dataStorage := include "ds.editor.dataStorage" . -}}
{{- $statStorage := include "ds.editor.statStorage" . -}}
{{- if or (ne $dataStorage "memory") (ne $statStorage "memory") -}}true{{- end -}}
{{- end -}}

{{/*
Whether editor data is kept in memory while more than one DocService Pod can run (replicas > 1 or autoscaling).
In memory mode the co-editing state is per Pod and the chart has no document-affinity routing.
*/}}
{{- define "ds.editor.memoryMultiReplica" -}}
{{- $dataStorage := include "ds.editor.dataStorage" . -}}
{{- if and (eq $dataStorage "memory") (or (gt (int .Values.docservice.replicas) 1) .Values.docservice.autoscaling.enabled) -}}true{{- end -}}
{{- end -}}

{{/*
Minimum DocumentServer version that supports Redis editor storage and the Redis TLS settings
(Euro-Office/DocumentServer PR #386). Empty until that DocumentServer release is tagged; while empty the
version gate in ds.editor.storage.validate is inactive. Set it to the released version (e.g. "X.Y.Z") when
chart and image are released together.
*/}}
{{- define "ds.redis.minImageVersion" -}}{{- end -}}

{{/*
Validate editor storage modes and their Redis topology requirements.
*/}}
{{- define "ds.editor.storage.validate" -}}
{{- $allowed := list "memory" "standalone" "sentinel" "cluster" -}}
{{- $dataStorage := include "ds.editor.dataStorage" . -}}
{{- $statStorage := include "ds.editor.statStorage" . -}}
{{- if and .Values.connections.redisClusterNodes .Values.connections.redisSentinelNodes -}}
  {{- fail "Redis Cluster and Redis Sentinel nodes cannot be configured together." -}}
{{- end -}}
{{- if and (eq (include "ds.redis.enabled" .) "true") .Values.connections.redisSentinelNodes (not (include "ds.redis.sentinel.noPass" .)) -}}
  {{- if and (empty .Values.connections.redisSentinelPassword) (empty .Values.connections.redisSentinelExistingSecret) -}}
    {{- fail "Authenticated Redis Sentinel requires connections.redisSentinelPassword or connections.redisSentinelExistingSecret." -}}
  {{- end -}}
{{- end -}}
{{- if not (has $dataStorage $allowed) -}}
  {{- fail (printf "Unsupported editorDataStorage %q. Possible values are memory, standalone, sentinel or cluster." $dataStorage) -}}
{{- end -}}
{{- if not (has $statStorage $allowed) -}}
  {{- fail (printf "Unsupported editorStatStorage %q. Possible values are memory, standalone, sentinel or cluster." $statStorage) -}}
{{- end -}}
{{- if and (ne $dataStorage "memory") (ne $statStorage "memory") (ne $dataStorage $statStorage) -}}
  {{- fail "editorDataStorage and editorStatStorage must use the same Redis topology when both are not memory." -}}
{{- end -}}
{{- $redisStorage := $dataStorage -}}
{{- if eq $redisStorage "memory" -}}
  {{- $redisStorage = $statStorage -}}
{{- end -}}
{{- if eq $redisStorage "sentinel" -}}
  {{- if not .Values.connections.redisSentinelNodes -}}
    {{- fail "Redis Sentinel editor storage requires connections.redisSentinelNodes." -}}
  {{- end -}}
{{- else if eq $redisStorage "cluster" -}}
  {{- if not .Values.connections.redisClusterNodes -}}
    {{- fail "Redis Cluster editor storage requires connections.redisClusterNodes." -}}
  {{- end -}}
{{- else if eq $redisStorage "standalone" -}}
  {{- if or .Values.connections.redisClusterNodes .Values.connections.redisSentinelNodes -}}
    {{- fail "Standalone editor storage cannot be combined with Redis Cluster or Sentinel nodes." -}}
  {{- end -}}
{{- end -}}
{{- if and (eq (include "ds.redis.enabled" .) "true") (not (include "ds.redis.noPass" .)) (empty .Values.connections.redisPassword) (empty .Values.connections.redisExistingSecret) -}}
  {{- fail "Authenticated Redis requires connections.redisPassword or connections.redisExistingSecret." -}}
{{- end -}}
{{- if eq (include "ds.redis.enabled" .) "true" -}}
  {{- $dbNum := toString (default "0" .Values.connections.redisDBNum) -}}
  {{- if not (regexMatch "^[0-9]+$" $dbNum) -}}
    {{- fail (printf "connections.redisDBNum must be a non-negative integer, got %q." $dbNum) -}}
  {{- end -}}
  {{- if and (eq $redisStorage "cluster") (ne (trimAll "0" $dbNum) "") -}}
    {{- fail (printf "Redis Cluster supports only database 0; connections.redisDBNum is %q. Use a dedicated Cluster or a different key prefix to separate environments." $dbNum) -}}
  {{- end -}}
  {{- if and .Values.connections.redisCAExistingSecret (not (or (include "ds.redis.tls" .) (include "ds.redis.sentinel.tls" .))) -}}
    {{- fail "connections.redisCAExistingSecret is set but connections.redisTLS and connections.redisSentinelTLS are both false: the CA would be ignored and Redis connections would not use TLS. Enable TLS or remove the CA secret." -}}
  {{- end -}}
{{- end -}}
{{- $legacyConnector := toString (default "" .Values.connections.redisConnectorName) -}}
{{- if and $legacyConnector (ne $legacyConnector "redis") -}}
  {{- fail (printf "connections.redisConnectorName (%q) was removed in chart 8.0.0. For Redis Sentinel set docservice.editorDataStorage: sentinel and connections.redisSentinelNodes (and redisSentinelGroupName); see the 8.0.0 CHANGELOG. Remove redisConnectorName from your values." $legacyConnector) -}}
{{- end -}}
{{- $redisWanted := eq (include "ds.redis.enabled" .) "true" -}}
{{- $minVersion := include "ds.redis.minImageVersion" . | trim -}}
{{- $imageVersion := include "ds.versionGate.version" . -}}
{{- if and $redisWanted $minVersion $imageVersion (semverCompare (printf "<%s-0" $minVersion) $imageVersion) -}}
  {{- fail (printf "Redis editor storage requires DocumentServer %s or later, but the docservice image tag is %s. Use a newer image or set docservice.editorDataStorage/editorStatStorage to memory." $minVersion (default .Values.images.tag .Values.docservice.image.tag)) -}}
{{- end -}}
true
{{- end -}}

{{/*
Get the DB password secret
*/}}
{{- define "ds.db.secretName" -}}
{{- if .Values.connections.dbPassword -}}
    {{- printf "%s-%s" .Release.Name (include "ds.resources.name" (list . .Values.commonNameSuffix "db")) -}}
{{- else if .Values.connections.dbExistingSecret -}}
    {{- printf "%s" (tpl .Values.connections.dbExistingSecret $) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if a secret object should be created for DB
*/}}
{{- define "ds.db.createSecret" -}}
{{- if or .Values.connections.dbPassword (not .Values.connections.dbExistingSecret) -}}
    {{- true -}}
{{- end -}}
{{- end -}}

{{/*
Return DB password
*/}}
{{- define "ds.db.password" -}}
{{- if not (empty .Values.connections.dbPassword) }}
    {{- .Values.connections.dbPassword }}
{{- else }}
    {{- required "A DB Password is required!" .Values.connections.dbPassword }}
{{- end }}
{{- end -}}

{{/*
Get the RabbitMQ password secret
*/}}
{{- define "ds.rabbitmq.secretName" -}}
{{- if .Values.connections.amqpPassword -}}
    {{- printf "%s-%s" .Release.Name (include "ds.resources.name" (list . .Values.commonNameSuffix "rabbitmq")) -}}
{{- else if .Values.connections.amqpExistingSecret -}}
    {{- printf "%s" (tpl .Values.connections.amqpExistingSecret $) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if a secret object should be created for RabbitMQ
*/}}
{{- define "ds.rabbitmq.createSecret" -}}
{{- if or .Values.connections.amqpPassword (not .Values.connections.amqpExistingSecret) -}}
    {{- true -}}
{{- end -}}
{{- end -}}

{{/*
Return RabbitMQ password
*/}}
{{- define "ds.rabbitmq.password" -}}
{{- if not (empty .Values.connections.amqpPassword) }}
    {{- .Values.connections.amqpPassword }}
{{- else }}
    {{- required "A RabbitMQ Password is required!" .Values.connections.amqpPassword }}
{{- end }}
{{- end -}}

{{/*
Get the Redis password secret
*/}}
{{- define "ds.redis.secretName" -}}
{{- if and .Values.connections.redisPassword (not (include "ds.redis.noPass" .)) -}}
    {{- printf "%s-%s" .Release.Name (include "ds.resources.name" (list . .Values.commonNameSuffix "redis")) -}}
{{- else if and (not (include "ds.redis.noPass" .)) .Values.connections.redisExistingSecret -}}
    {{- printf "%s" (tpl .Values.connections.redisExistingSecret $) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if a secret object should be created for Redis
*/}}
{{- define "ds.redis.createSecret" -}}
{{- if or (and .Values.connections.redisPassword (not (include "ds.redis.noPass" .))) (and (not (include "ds.redis.noPass" .)) (not .Values.connections.redisExistingSecret)) -}}
    {{- true -}}
{{- end -}}
{{- end -}}

{{/*
Return Redis password
*/}}
{{- define "ds.redis.password" -}}
{{- if not (empty .Values.connections.redisPassword) }}
    {{- .Values.connections.redisPassword }}
{{- else if include "ds.redis.noPass" . }}
    {{- printf "" }}
{{- else }}
    {{- required "A Redis Password is required!" .Values.connections.redisPassword }}
{{- end }}
{{- end -}}

{{/*
Get the Redis Sentinel password secret
*/}}
{{- define "ds.redis.sentinel.secretName" -}}
{{- if and .Values.connections.redisSentinelPassword (not (include "ds.redis.sentinel.noPass" .)) -}}
    {{- printf "%s-%s" .Release.Name (include "ds.resources.name" (list . .Values.commonNameSuffix "redis-sentinel")) -}}
{{- else if and (not (include "ds.redis.sentinel.noPass" .)) .Values.connections.redisSentinelExistingSecret -}}
    {{- printf "%s" (tpl .Values.connections.redisSentinelExistingSecret $) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if a secret object should be created for Redis Sentinel
*/}}
{{- define "ds.redis.sentinel.createSecret" -}}
{{- if or (and .Values.connections.redisSentinelPassword (not (include "ds.redis.sentinel.noPass" .))) (and (not (include "ds.redis.sentinel.noPass" .)) (not .Values.connections.redisSentinelExistingSecret)) -}}
    {{- true -}}
{{- end -}}
{{- end -}}

{{/*
Return Redis Sentinel password
*/}}
{{- define "ds.redis.sentinel.password" -}}
{{- if not (empty .Values.connections.redisSentinelPassword) }}
    {{- .Values.connections.redisSentinelPassword }}
{{- else if include "ds.redis.sentinel.noPass" . }}
    {{- printf "" }}
{{- else }}
    {{- required "A Redis Sentinel Password is required!" .Values.connections.redisSentinelPassword }}
{{- end }}
{{- end -}}

{{/* Render the native Redis user and secret variables, only for the Pods that use Redis (not the Converter). */}}
{{- define "ds.redis.env" -}}
{{- if eq (include "ds.redis.enabled" .) "true" }}
{{- if and (not (include "ds.redis.noPass" .)) .Values.connections.redisUser }}
- name: REDIS_SERVER_USER
  value: {{ .Values.connections.redisUser | quote }}
{{- end }}
{{- if not (include "ds.redis.noPass" .) }}
- name: REDIS_SERVER_PWD
  valueFrom:
    secretKeyRef:
      name: {{ template "ds.redis.secretName" . }}
      key: {{ .Values.connections.redisSecretKeyName }}
{{- end }}
{{- if and .Values.connections.redisSentinelNodes (not (include "ds.redis.sentinel.noPass" .)) .Values.connections.redisSentinelUser }}
- name: REDIS_SENTINEL_USER
  value: {{ .Values.connections.redisSentinelUser | quote }}
{{- end }}
{{- if and .Values.connections.redisSentinelNodes (not (include "ds.redis.sentinel.noPass" .)) }}
- name: REDIS_SENTINEL_PWD
  valueFrom:
    secretKeyRef:
      name: {{ template "ds.redis.sentinel.secretName" . }}
      key: {{ .Values.connections.redisSentinelSecretKeyName }}
{{- end }}
{{- end }}
{{- end -}}

{{/* Share Redis CA trust between the Docservice and Adminpanel containers and the connectivity hook (only when Redis is used). */}}
{{- define "ds.redis.ca.enabled" -}}
{{- $tls := or (include "ds.redis.tls" .) (include "ds.redis.sentinel.tls" .) -}}
{{- if and (eq (include "ds.redis.enabled" .) "true") .Values.connections.redisCAExistingSecret $tls -}}
true
{{- end -}}
{{- end -}}

{{- define "ds.redis.ca.volume" -}}
{{- if include "ds.redis.ca.enabled" . }}
- name: redis-ca-certificates
  secret:
    secretName: {{ tpl .Values.connections.redisCAExistingSecret . | quote }}
    items:
    - key: {{ .Values.connections.redisCASecretKeyName | quote }}
      path: ca.crt
{{- end }}
{{- end -}}

{{- define "ds.redis.ca.mount" -}}
{{- if include "ds.redis.ca.enabled" . }}
- name: redis-ca-certificates
  mountPath: /etc/redis-ca-certificates
  readOnly: true
{{- end }}
{{- end -}}

{{- define "ds.redis.ca.env" -}}
{{- $overrides := dict }}
{{- range .extraEnvVars }}
{{- $_ := set $overrides .name true }}
{{- end }}
{{- if and (include "ds.redis.ca.enabled" .context) (not (hasKey $overrides "NODE_EXTRA_CA_CERTS")) }}
- name: NODE_EXTRA_CA_CERTS
  value: /etc/redis-ca-certificates/ca.crt
{{- end }}
{{- end -}}

{{- define "ds.redis.ca.testEnv" -}}
{{- if include "ds.redis.ca.enabled" . }}
{{- $overrides := dict }}
{{- range .Values.tests.extraEnvVars }}
{{- $_ := set $overrides .name true }}
{{- end }}
{{- if and (include "ds.redis.tls" .) (not (hasKey $overrides "REDIS_SERVER_CA_CERTS")) }}
- name: REDIS_SERVER_CA_CERTS
  value: /etc/redis-ca-certificates/ca.crt
{{- end }}
{{- if and (include "ds.redis.sentinel.tls" .) (not (hasKey $overrides "REDIS_SENTINEL_CA_CERTS")) }}
- name: REDIS_SENTINEL_CA_CERTS
  value: /etc/redis-ca-certificates/ca.crt
{{- end }}
{{- end }}
{{- end -}}

{{/*
Get the info auth password secret
*/}}
{{- define "ds.info.secretName" -}}
{{- if .Values.proxy.infoAllowedExistingSecret -}}
    {{- printf "%s" (tpl .Values.proxy.infoAllowedExistingSecret $) -}}
{{- else if .Values.proxy.infoAllowedUser -}}
    {{- printf "%s-%s" .Release.Name (include "ds.resources.name" (list . .Values.commonNameSuffix "info-auth")) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if a secret object should be created for info auth
*/}}
{{- define "ds.info.createSecret" -}}
{{- if and .Values.proxy.infoAllowedUser (not .Values.proxy.infoAllowedExistingSecret) -}}
    {{- true -}}
{{- end -}}
{{- end -}}

{{/*
Get the secure link secret name
*/}}
{{- define "ds.secureLinkSecret.secretName" -}}
{{- if .Values.proxy.secureLinkExistingSecret -}}
    {{- printf "%s" (tpl .Values.proxy.secureLinkExistingSecret $) -}}
{{- else -}}
    {{- printf "%s" (include "ds.resources.name" (list . .Values.commonNameSuffix "link-secret")) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if a secret object should be created for secure link
*/}}
{{- define "ds.secureLinkSecret.createSecret" -}}
{{- if empty .Values.proxy.secureLinkExistingSecret }}
    {{- true -}}
{{- end -}}
{{- end -}}

{{/*
Get the PVC name
*/}}
{{- define "ds.pvc.name" -}}
{{- $context := index . 0 -}}
{{- $pvcExistingClaim := index . 1 -}}
{{- $pvcName := index . 2 -}}
{{- if $pvcExistingClaim -}}
    {{- printf "%s" (tpl $pvcExistingClaim $context) -}}
{{- else }}
    {{- printf "%s" (include "ds.resources.name" (list $context $context.Values.commonNameSuffix $pvcName)) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if a pvc object should be created
*/}}
{{- define "ds.pvc.create" -}}
{{- if empty . }}
    {{- true -}}
{{- end -}}
{{- end -}}

{{/*
Get the license name
*/}}
{{- define "ds.license.secretName" -}}
{{- if .Values.license.existingSecret -}}
    {{- printf "%s" (tpl .Values.license.existingSecret $) -}}
{{- else }}
    {{- printf "%s" (include "ds.resources.name" (list . .Values.commonNameSuffix "license")) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if a secret object should be created for license
*/}}
{{- define "ds.license.createSecret" -}}
{{- if and (empty .Values.license.existingSecret) (empty .Values.license.existingClaim) }}
    {{- true -}}
{{- end -}}
{{- end -}}

{{/*
Get the jwt name
*/}}
{{- define "ds.jwt.secretName" -}}
{{- if .Values.jwt.existingSecret -}}
    {{- printf "%s" (tpl .Values.jwt.existingSecret $) -}}
{{- else }}
    {{- printf "%s" (include "ds.resources.name" (list . .Values.commonNameSuffix "jwt")) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if a secret object should be created for jwt
*/}}
{{- define "ds.jwt.createSecret" -}}
{{- if empty .Values.jwt.existingSecret }}
    {{- true -}}
{{- end -}}
{{- end -}}

{{/*
Get the service name for ds
*/}}
{{- define "ds.svc.name" -}}
{{- if .Values.service.existing -}}
    {{- printf "%s" (tpl .Values.service.existing $) -}}
{{- else }}
    {{- printf "%s" (include "ds.resources.name" (list . .Values.commonNameSuffix "documentserver")) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if a service object should be created for ds
*/}}
{{- define "ds.svc.create" -}}
{{- if empty .Values.service.existing }}
    {{- true -}}
{{- end -}}
{{- end -}}

{{/*
Return the directory with the bundled sql scripts for the configured database type
*/}}
{{- define "ds.sql.dir" -}}
{{- $dirs := dict "postgres" "postgresql" "mysql" "mysql" "mariadb" "mysql" "mssql" "mssql" "oracle" "oracle" "dameng" "dameng" -}}
{{- required (printf "Unsupported connections.dbType: %s" .Values.connections.dbType) (get $dirs .Values.connections.dbType) -}}
{{- end -}}

{{/*
Return the path of a sql script inside the job container
Usage: include "ds.sql.path" (list . "createdb" .Values.install.existingConfigmap.tblCreate)
Uses the file mounted from the existing ConfigMap if its name is set, otherwise the file bundled in the utils image
*/}}
{{- define "ds.sql.path" -}}
{{- $ctx := index . 0 -}}
{{- $file := index . 1 -}}
{{- $override := index . 2 -}}
{{- if $override.name -}}
    {{- printf "/scripts/%s" $override.keyName -}}
{{- else -}}
    {{- printf "/scripts/schema/%s/%s.sql" (include "ds.sql.dir" $ctx) $file -}}
{{- end -}}
{{- end -}}

{{/*
Shell snippet that checks that the sql scripts exist in the job container and stops the job if one is missing
Usage: include "ds.sql.check" (list "$REMOVE_SQL" "$CREATE_SQL") | nindent 4
Takes a list of paths (shell expressions); prints "Using SQL script <path>" for each one found
*/}}
{{- define "ds.sql.check" -}}
for SQL_FILE in{{ range . }} {{ . | quote }}{{ end }}; do
  if [ ! -f "$SQL_FILE" ]; then
    echo -e "\e[0;31m SQL script $SQL_FILE not found \e[0m"
    exit 1
  fi
  echo "Using SQL script $SQL_FILE"
done
{{- end -}}

{{/*
Get the configmap name containing the ds upgrade script
*/}}
{{- define "ds.upgrade.configMapName" -}}
{{- if .Values.upgrade.existingConfigmap.dsStop -}}
    {{- printf "%s" (tpl .Values.upgrade.existingConfigmap.dsStop $) -}}
{{- else }}
    {{- printf "%s" (include "ds.resources.name" (list . .Values.commonNameSuffix "pre-upgrade")) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if a configmap object containing the ds upgrade script should be created
*/}}
{{- define "ds.upgrade.createConfigMap" -}}
{{- if empty .Values.upgrade.existingConfigmap.dsStop }}
    {{- true -}}
{{- end -}}
{{- end -}}

{{/*
Return the configmap name of removing tables for upgrade
*/}}
{{- define "ds.upgrade.configmap.tblRemove.name" -}}
{{- if not (empty .Values.upgrade.existingConfigmap.tblRemove.name) }}
    {{- .Values.upgrade.existingConfigmap.tblRemove.name }}
{{- end }}
{{- end -}}

{{/*
Return the configmap name of creating tables for upgrade
*/}}
{{- define "ds.upgrade.configmap.tblCreate.name" -}}
{{- if not (empty .Values.upgrade.existingConfigmap.tblCreate.name) }}
    {{- .Values.upgrade.existingConfigmap.tblCreate.name }}
{{- end }}
{{- end -}}

{{/*
Get the configmap name containing the ds rollback script
*/}}
{{- define "ds.rollback.configMapName" -}}
{{- if .Values.rollback.existingConfigmap.dsStop -}}
    {{- printf "%s" (tpl .Values.rollback.existingConfigmap.dsStop $) -}}
{{- else }}
    {{- printf "%s" (include "ds.resources.name" (list . .Values.commonNameSuffix "pre-rollback")) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if a configmap object containing the ds rollback script should be created
*/}}
{{- define "ds.rollback.createConfigMap" -}}
{{- if empty .Values.rollback.existingConfigmap.dsStop }}
    {{- true -}}
{{- end -}}
{{- end -}}

{{/*
Return the configmap name of removing tables for rollback
*/}}
{{- define "ds.rollback.configmap.tblRemove.name" -}}
{{- if not (empty .Values.rollback.existingConfigmap.tblRemove.name) }}
    {{- .Values.rollback.existingConfigmap.tblRemove.name }}
{{- end }}
{{- end -}}

{{/*
Return the configmap name of creating tables for rollback
*/}}
{{- define "ds.rollback.configmap.tblCreate.name" -}}
{{- if not (empty .Values.rollback.existingConfigmap.tblCreate.name) }}
    {{- .Values.rollback.existingConfigmap.tblCreate.name }}
{{- end }}
{{- end -}}

{{/*
Get the configmap name containing the ds delete script
*/}}
{{- define "ds.delete.configMapName" -}}
{{- if .Values.delete.existingConfigmap.dsStop -}}
    {{- printf "%s" (tpl .Values.delete.existingConfigmap.dsStop $) -}}
{{- else }}
    {{- printf "%s" (include "ds.resources.name" (list . .Values.commonNameSuffix "pre-delete")) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if a configmap object containing the ds delete script should be created
*/}}
{{- define "ds.delete.createConfigMap" -}}
{{- if empty .Values.delete.existingConfigmap.dsStop }}
    {{- true -}}
{{- end -}}
{{- end -}}

{{/*
Return the configmap name of deleting tables for rollback
*/}}
{{- define "ds.delete.configmap.tblRemove.name" -}}
{{- if not (empty .Values.delete.existingConfigmap.tblRemove.name) }}
    {{- .Values.delete.existingConfigmap.tblRemove.name }}
{{- end }}
{{- end -}}

{{/*
Get the configmap name containing the initdb script
*/}}
{{- define "ds.install.configMapName" -}}
{{- if .Values.install.existingConfigmap.initdb -}}
    {{- printf "%s" (tpl .Values.install.existingConfigmap.initdb $) -}}
{{- else }}
    {{- printf "%s" (include "ds.resources.name" (list . .Values.commonNameSuffix "pre-install")) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if a configmap object containing the initdb script should be created
*/}}
{{- define "ds.install.createConfigMap" -}}
{{- if empty .Values.install.existingConfigmap.initdb }}
    {{- true -}}
{{- end -}}
{{- end -}}

{{/*
Return the configmap name of creating tables for install ds
*/}}
{{- define "ds.install.configmap.tblCreate.name" -}}
{{- if not (empty .Values.install.existingConfigmap.tblCreate.name) }}
    {{- .Values.install.existingConfigmap.tblCreate.name }}
{{- end }}
{{- end -}}

{{/*
Get the configmap name containing the ds clearCache script
*/}}
{{- define "ds.clearCache.configMapName" -}}
{{- if .Values.clearCache.existingConfigmap.name -}}
    {{- printf "%s" (tpl .Values.clearCache.existingConfigmap.name $) -}}
{{- else }}
    {{- printf "%s" (include "ds.resources.name" (list . .Values.commonNameSuffix "clear-cache")) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if a configmap object containing the ds clearCache script should be created
*/}}
{{- define "ds.clearCache.createConfigMap" -}}
{{- if empty .Values.clearCache.existingConfigmap.name }}
    {{- true -}}
{{- end -}}
{{- end -}}

{{/*
Get the configmap name containing the ds resumeServer script
*/}}
{{- define "ds.resumeServer.configMapName" -}}
{{- if .Values.resumeServer.existingConfigmap.name -}}
    {{- printf "%s" (tpl .Values.resumeServer.existingConfigmap.name $) -}}
{{- else }}
    {{- printf "%s" (include "ds.resources.name" (list . .Values.commonNameSuffix "resume-server")) -}}
{{- end -}}
{{- end -}}

{{/*
Return true if a configmap object containing the ds resumeServer script should be created
*/}}
{{- define "ds.resumeServer.createConfigMap" -}}
{{- if empty .Values.resumeServer.existingConfigmap.name }}
    {{- true -}}
{{- end -}}
{{- end -}}

{{/*
Get the ds labels
*/}}
{{- define "ds.labels.commonLabels" -}}
{{- $commonLabels := .Values.commonLabels | deepCopy }}
{{- if not (empty .Values.commonMatchLabels) }}
    {{- $commonLabels = merge $commonLabels (.Values.commonMatchLabels | deepCopy) }}
{{- end }}
{{- range $key, $value := $commonLabels }}
{{ $key }}: {{ tpl $value $ }}
{{- end }}
{{- end -}}

{{/*
Get the common labels used in matchLabels selector expressions
*/}}
{{- define "ds.labels.matchLabels" -}}
{{- $commonMatchLabels := default .Values.commonLabels .Values.commonMatchLabels }}
{{- range $key, $value := $commonMatchLabels }}
{{ $key }}: {{ tpl $value $ }}
{{- end }}
{{- end -}}

{{/*
Get the ds annotations
*/}}
{{- define "ds.annotations.commonAnnotations" -}}
{{- $annotations := toYaml .keyName }}
{{- if contains "{{" $annotations }}
    {{- tpl $annotations .context }}
{{- else }}
    {{- $annotations }}
{{- end }}
{{- end -}}

{{/*
Get the ds Service Account name
*/}}
{{- define "ds.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
    {{ default (printf "%s" (include "ds.resources.name" (list . .Values.commonNameSuffix .Release.Name))) .Values.serviceAccount.name }}
{{- else -}}
    {{ default "default" .Values.serviceAccount.name }}
{{- end -}}
{{- end -}}

{{/*
Get the ds Resource name
*/}}
{{- define "ds.resources.name" -}}
{{- $context := index . 0 -}}
{{- $suffixName := index . 1 -}}
{{- $resourceName := index . 2 -}}
{{- if $suffixName -}}
    {{- printf "%s-%s" $resourceName (tpl $suffixName $context) -}}
{{- else -}}
    {{- printf "%s" $resourceName -}}
{{- end -}}
{{- end -}}

{{/*
Get the ds Namespace
*/}}
{{- define "ds.namespace" -}}
{{- if .Values.namespaceOverride -}}
    {{- .Values.namespaceOverride -}}
{{- else -}}
    {{- .Release.Namespace -}}
{{- end -}}
{{- end -}}

{{/*
Get the ds Grafana Namespace
*/}}
{{- define "ds.grafana.namespace" -}}
{{- if .Values.grafana.namespace -}}
    {{- .Values.grafana.namespace -}}
{{- else if .Values.namespaceOverride -}}
    {{- .Values.namespaceOverride -}}
{{- else -}}
    {{- .Release.Namespace -}}
{{- end -}}
{{- end -}}

{{/*
Get the ds virtual path with trailing slash
/                   -> /
/path               -> /path/
/path/              -> /path/
/path/path          -> /path/path/
/path/path/         -> /path/path/
/path(/|$)(.*)      -> /path(/|$)(.*)
/path/path(/|$)(.*) -> /path/path(/|$)(.*)
*/}}
{{- define "ds.path.withTrailingSlash" -}}
{{- $pathValue := . -}}
{{- if hasSuffix "/" $pathValue -}}
    {{- printf "%s" $pathValue -}}
{{- else if hasSuffix "(/|$)(.*)" $pathValue -}}
    {{- printf "%s" $pathValue -}}
{{- else -}}
    {{- printf "%s/" $pathValue -}}
{{- end -}}
{{- end -}}

{{/*
Get the ds virtual path without trailing slash
/                   -> /
/path               -> /path
/path/              -> /path
/path/path          -> /path/path
/path/path/         -> /path/path
/path(/|$)(.*)      -> /path
/path/path(/|$)(.*) -> /path/path
*/}}
{{- define "ds.path.withoutTrailingSlash" -}}
{{- $pathValue := . -}}
{{- if hasSuffix "(/|$)(.*)" $pathValue -}}
    {{- $pathValue = trimSuffix "(/|$)(.*)" $pathValue -}}
{{- end -}}
{{- trimSuffix "/" $pathValue | default "/" -}}
{{- end -}}

{{/*
Get ds url
*/}}
{{- define "ds.dsUrl" -}}
{{- if not (hasSuffix "/" .) -}}
  {{- printf "%s/" . -}}
{{- else }}
  {{- printf "%s" . -}}
{{- end -}}
{{- end -}}

{{/*
Get ds url for example
*/}}
{{- define "ds.example.dsUrl" -}}
{{- $pathInput := (tpl .Values.example.dsUrl $) -}}
{{- if eq $pathInput "/" -}}
  {{- if .Values.ingress.enabled -}}
    {{- $pathInput = .Values.ingress.path -}}
  {{- else if .Values.openshift.route.enabled -}}
    {{- $pathInput = .Values.openshift.route.path -}}
  {{- end -}}
  {{- if hasSuffix "(/|$)(.*)" $pathInput -}}
    {{- $pathInput = trimSuffix "(/|$)(.*)" $pathInput -}}
    {{- include "ds.dsUrl" $pathInput -}}
  {{- else }}
    {{- include "ds.dsUrl" $pathInput -}}
  {{- end -}}
{{- else }}
  {{- include "ds.dsUrl" $pathInput -}}
{{- end -}}
{{- end -}}

{{/*
Get the Docs image repository
*/}}
{{- define "ds.imageRepository" -}}
{{- $context := index . 0 -}}
{{- $repo := index . 1 -}}
{{- $installationType := $context.Values.global.installationType -}}
{{- $repoProductName := $context.Values.product.name -}}
{{- if and $installationType (eq $repoProductName "onlyoffice" ) (contains (printf "%s/" $repoProductName) $repo) -}}
    {{- if (eq $installationType "DEVELOPER" ) -}}
        {{- $installationType = "-de" -}}
    {{- else if (eq $installationType "ENTERPRISE" ) -}}
        {{- $installationType = "-ee" -}}
    {{- end -}}
    {{- if and $installationType (not (contains "-de" $repo)) (not (contains "-ee" $repo)) -}}
        {{- printf "%s%s" $repo $installationType -}}
    {{- else if and $installationType (contains "-de" $repo) -}}
        {{- $repo | replace "-de" $installationType -}}
    {{- else if and $installationType (contains "-ee" $repo) -}}
        {{- $repo | replace "-ee" $installationType -}}
    {{- else if not $installationType -}}
        {{- if contains "-de" $repo -}}
            {{- trimSuffix "-de" $repo -}}
        {{- else if contains "-ee" $repo -}}
            {{- trimSuffix "-ee" $repo -}}
        {{- else -}}
            {{- $repo -}}
        {{- end -}}
    {{- end -}}
{{- else -}}
    {{- $repo -}}
{{- end -}}
{{- end -}}

{{/*
Get the Secret value
*/}}
{{- define "ds.secrets.lookup" -}}
{{- $context := index . 0 -}}
{{- $existValue := index . 1 -}}
{{- $getSecretName := index . 2 -}}
{{- $getSecretKey := index . 3 -}}
{{- $length := 16 -}}
{{- if ge (len .) 5 -}}
    {{- $length = index . 4 -}}
{{- end -}}
{{- if not $existValue }}
    {{- $secret_lookup := (lookup "v1" "Secret" $context.Release.Namespace $getSecretName).data }}
    {{- $getSecretValue := (get $secret_lookup $getSecretKey) | b64dec }}
    {{- if $getSecretValue -}}
        {{- printf "%s" $getSecretValue -}}
    {{- else -}}
        {{- printf "%s" (randAlpha $length) -}}
    {{- end -}}
{{- else -}}
    {{- printf "%s" $existValue -}}
{{- end -}}
{{- end -}}

{{/*
Concatenate the rendered output of the given chart templates.
Usage: include "ds.checksum.templates" (list . "configmaps/documentserver.yaml" ...)
*/}}
{{- define "ds.checksum.templates" -}}
{{- $context := first . -}}
{{- range rest . -}}
{{- include (print $context.Template.BasePath "/" .) $context -}}
{{- end -}}
{{- end -}}

{{/*
Deterministic inputs of the Secrets that use ds.secrets.lookup (their rendered output is random
under `helm template`, so the input values are used instead). Empty if the Secret is not created by the chart
*/}}
{{- define "ds.checksum.jwtInput" -}}
{{- if eq (include "ds.jwt.createSecret" .) "true" -}}
{{- toJson .Values.jwt -}}
{{- end -}}
{{- end -}}

{{- define "ds.checksum.secureLinkInput" -}}
{{- if eq (include "ds.secureLinkSecret.createSecret" .) "true" -}}
{{- .Values.proxy.secureLinkSecret -}}
{{- end -}}
{{- end -}}

{{- define "ds.checksum.infoAuthInput" -}}
{{- if eq (include "ds.info.createSecret" .) "true" -}}
{{- .Values.proxy.infoAllowedPassword -}}
{{- end -}}
{{- end -}}

{{/*
Render checksum annotations for the pod template. Entries with empty input are skipped.
A key that is also set in the user podAnnotations is skipped, so the user value wins and no duplicate key is rendered.
Usage: include "ds.annotations.checksums" (dict "podAnnotations" .Values.docservice.podAnnotations "checksums" (dict "checksum/config" "<input>"))
*/}}
{{- define "ds.annotations.checksums" -}}
{{- $user := default dict .podAnnotations -}}
{{- range $key, $input := .checksums }}
{{- if and $input (not (hasKey $user $key)) }}
{{ $key }}: {{ $input | sha256sum }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
Version gate for the pre-upgrade and pre-rollback jobs.
The numeric version of the target docservice tag: a leading "v" is stripped and the numeric prefix is taken, optionally
followed by a "-<suffix>" (v9.3.7-1 and 9.3.7-rc.1 give 9.3.7). Empty for tags without a numeric version (nightly, latest).
*/}}
{{- define "ds.versionGate.version" -}}
{{- $tag := default .Values.images.tag .Values.docservice.image.tag | toString | trimPrefix "v" -}}
{{- $num := regexFind "^[0-9]+(\\.[0-9]+)+" $tag -}}
{{- $rest := trimPrefix $num $tag -}}
{{- if and $num (or (eq $rest "") (hasPrefix "-" $rest)) -}}
{{- $num -}}
{{- end -}}
{{- end -}}

{{/*
Environment of the version gate. OLD_* values are those of the release that is running now: the `documentserver`
ConfigMap is not a hook, so it still has the old values while the pre-upgrade/pre-rollback hooks run.
The TARGET_DB_* values use the same expressions as the `documentserver` ConfigMap.
*/}}
{{- define "ds.versionGate.env" -}}
{{- $cm := include "ds.resources.name" (list . .Values.commonNameSuffix "documentserver") -}}
- name: TARGET_TAG
  value: {{ default .Values.images.tag .Values.docservice.image.tag | quote }}
- name: CONVERTER_TAG
  value: {{ default .Values.images.tag .Values.converter.image.tag | quote }}
- name: TARGET_VERSION
  value: {{ include "ds.versionGate.version" . | quote }}
- name: OLD_TAG
  valueFrom:
    configMapKeyRef:
      name: {{ $cm }}
      key: STORAGE_SUBDIRECTORY_NAME
      optional: true
- name: TARGET_DB_TYPE
  value: {{ include "ds.db.type" . | quote }}
- name: TARGET_DB_HOST
  value: {{ .Values.connections.dbHost | quote }}
- name: TARGET_DB_PORT
  value: {{ .Values.connections.dbPort | quote }}
- name: TARGET_DB_NAME
  value: {{ .Values.connections.dbName | quote }}
- name: TARGET_DB_USER
  value: {{ .Values.connections.dbUser | quote }}
{{- range $key := list "DB_TYPE" "DB_HOST" "DB_PORT" "DB_NAME" "DB_USER" }}
- name: OLD_{{ $key }}
  valueFrom:
    configMapKeyRef:
      name: {{ $cm }}
      key: {{ $key }}
      optional: true
{{- end }}
{{- end -}}

{{/*
Version gate script. Exits 0 (nothing to do) only if the old and the target docservice tags are equal, the converter tag
is the target tag, the database connection (type, host, port, name and, if known, user) is unchanged, and all samples of
/index.html (the Service balances them over the docservice Pods) report the target version. In every other case,
including an unreachable server or a missing old value, the script continues with the full procedure.
*/}}
{{- define "ds.versionGate.script" -}}
# Version gate: nothing to stop or reset if the version and the database do not change
version_unchanged() {
  [ -n "${TARGET_VERSION}" ] && [ -n "${OLD_TAG}" ] && [ "${OLD_TAG}" = "${TARGET_TAG}" ] && [ "${CONVERTER_TAG}" = "${TARGET_TAG}" ] || return 1
  [ -n "${OLD_DB_TYPE}" ] && [ "${OLD_DB_TYPE}" = "${TARGET_DB_TYPE}" ] || return 1
  [ -n "${OLD_DB_HOST}" ] && [ "${OLD_DB_HOST}" = "${TARGET_DB_HOST}" ] || return 1
  [ -n "${OLD_DB_PORT}" ] && [ "${OLD_DB_PORT}" = "${TARGET_DB_PORT}" ] || return 1
  [ -n "${OLD_DB_NAME}" ] && [ "${OLD_DB_NAME}" = "${TARGET_DB_NAME}" ] || return 1
  [ -z "${OLD_DB_USER}" ] || [ "${OLD_DB_USER}" = "${TARGET_DB_USER}" ] || return 1
  local page
  for _ in 1 2 3 4 5; do
    page="$(curl -sf --connect-timeout 3 --max-time 5 http://{{ include "ds.resources.name" (list . .Values.commonNameSuffix "docservice") }}:8000/index.html)" || return 1
    case "${page}" in
      *"Version: ${TARGET_VERSION}. Build:"*) ;;
      *) return 1 ;;
    esac
  done
}
if version_unchanged; then
  echo -e "\e[0;32m The version ${TARGET_VERSION} and the database are unchanged, the server is not stopped and the tables are not reset \e[0m"
  exit 0
fi
{{- end -}}

{{/*
The script body that switches the document server back on (DELETE /internal/cluster/inactive, verified with GET).
Used by the resume-server hook (resume.sh) and by the pre-upgrade/pre-rollback jobs when they stop an upgrade on purpose,
because the post-upgrade/post-rollback hook does not run when a pre-hook fails. No shebang.
*/}}
{{- define "ds.resumeServer.script" -}}
# Switches the document server back on after an upgrade or a rollback.
# The pre-upgrade/pre-rollback hooks switch it off (PUT /internal/cluster/inactive); the flag is kept
# in the memory of every docservice process and is cleared only by DELETE or by a restart of the Pod.
# The server publishes the new state to all docservice Pods first and only then waits (up to ~30 min) for
# the running saves to finish. Every DELETE starts a new server-side run (it also resets a shared counter),
# so the request is not repeated blindly: the result is verified with GET and DELETE is sent again
# only if the flag is still set after a grace period.
URL="http://{{ include "ds.resources.name" (list . .Values.commonNameSuffix "docservice") }}:8000/internal/cluster/inactive"
DEADLINE="${DEADLINE_SECONDS:-210}"
ATTEMPT="${ATTEMPT_TIMEOUT_SECONDS:-10}"
GRACE="${GRACE_SECONDS:-10}"
START="${SECONDS}"
deleted=0
deleted_at=0
backoff=2
PROBE=down

elapsed() { echo $((SECONDS - START)); }
log() { echo "[$(elapsed)s] $*"; }
pause() {
  local remain=$((DEADLINE - $(elapsed)))
  [ "$1" -gt "$remain" ] && set -- "$remain"
  [ "$1" -gt 0 ] && sleep "$1"
}

# Sends DELETE. Returns 0 if the connection to a server was established (the state is published
# right after the request is accepted, a reply is not needed), 1 if no server could be reached.
send_delete() {
  local limit="$1" out http tconn
  [ "${limit}" -gt "${ATTEMPT}" ] && limit="${ATTEMPT}"
  [ "${limit}" -lt 1 ] && limit=1
  out="$(curl -s -o /dev/null --connect-timeout 5 --max-time "${limit}" -w '%{http_code} %{time_connect}' -X DELETE "${URL}")"
  http="${out% *}"
  tconn="${out#* }"
  if [ "${http}" != "000" ] || [[ "${tconn}" =~ [1-9] ]]; then
    return 0
  fi
  return 1
}

# Reads the state 3 times. PROBE=false: all answers are {"shutdown":false}; true: at least one answer is
# {"shutdown":true}; partial: some answers are missing; down: no answer at all.
probe() {
  local body ok=0 answered=0 flagged=0
  for _ in 1 2 3; do
    body="$(curl -sf --connect-timeout 3 --max-time 5 "${URL}")" || continue
    answered=$((answered + 1))
    case "${body}" in
      *'"shutdown":false'*) ok=$((ok + 1)) ;;
      *'"shutdown":true'*) flagged=1 ;;
    esac
  done
  if [ "${flagged}" -eq 1 ]; then PROBE=true
  elif [ "${ok}" -eq 3 ]; then PROBE=false
  elif [ "${answered}" -eq 0 ]; then PROBE=down
  else PROBE=partial
  fi
}

while [ "$(elapsed)" -lt "${DEADLINE}" ]; do
  if [ "${deleted}" -eq 0 ]; then
    log "Sending DELETE ${URL}"
    if send_delete $((DEADLINE - $(elapsed))); then
      deleted=1
      deleted_at="$(elapsed)"
      log "DELETE was accepted by the server"
    else
      log "The server is not reachable yet, retry in ${backoff}s"
      pause "${backoff}"
      backoff=$((backoff * 2))
      [ "${backoff}" -gt 15 ] && backoff=15
      continue
    fi
  fi
  probe
  if [ "${PROBE}" = "false" ]; then
    echo -e "\e[0;32m The server is switched on \e[0m"
    exit 0
  fi
  log "The server state is not confirmed yet (${PROBE})"
  if [ "${PROBE}" = "true" ] && [ $(($(elapsed) - deleted_at)) -ge "${GRACE}" ]; then
    log "The server is still switched off ${GRACE}s after DELETE, sending it again"
    if send_delete $((DEADLINE - $(elapsed))); then
      deleted_at="$(elapsed)"
    fi
  fi
  pause 2
done

# The final decision uses the LAST probe: fail only if the server answered and is still switched off.
# No answer or a partial answer usually means that Pods are being replaced (they start switched on).
if [ "${PROBE}" = "true" ]; then
  echo -e "\e[0;31m The server is still switched off after ${DEADLINE}s. Switch it on manually: curl -X DELETE ${URL} \e[0m"
  exit 1
fi
echo -e "\e[0;33m WARNING: the server state could not be confirmed within ${DEADLINE}s (${PROBE}). Pods that are being replaced start switched on; if editors are refused later, run: curl -X DELETE ${URL} \e[0m"
exit 0
{{- end -}}

{{/*
Unsaved edits guard of the pre-upgrade and pre-rollback jobs.

After the server was switched off it has saved every open document. Rows that are still in doc_changes belong to
documents that nobody has open and whose save failed earlier (the last editor closed while the database, Redis or
RabbitMQ failed). The jobs drop that table, so these edits would be lost for good. The guard stops the job instead.

ds.unsavedChanges.active: "true" unless the drop flag (dict "value" "name") is on. The flag is parsed with ds.bool,
so the string "false" never switches the guard off by accident, and a wrong value fails the render.
ds.unsavedChanges.exitCode: the exit code of the "edits found" stop. The Jobs map it to podFailurePolicy FailJob,
so that backoffLimit does not run the job (and the server shutdown that closes every session) again.
*/}}
{{- define "ds.unsavedChanges.active" -}}
{{- if not (include "ds.bool" .) -}}true{{- end -}}
{{- end -}}

{{- define "ds.unsavedChanges.exitCode" -}}64{{- end -}}

{{/*
Arguments (dict): ctx = root context, value = the drop flag (the rollback job has none: helm rollback takes no values), name = its name in values.yaml, hook = "upgrade" or "rollback".
Renders nothing when the guard is off. Dameng is not checked: only a warning is printed.
*/}}
{{- define "ds.unsavedChanges.guard" -}}
{{- $ctx := .ctx -}}
{{- $db := $ctx.Values.connections -}}
{{- if include "ds.unsavedChanges.active" (dict "value" .value "name" .name) -}}
{{- if eq $db.dbType "dameng" -}}
echo -e "\e[0;33m WARNING: doc_changes is not checked for unsaved edits on Dameng; edits of documents whose save failed are dropped with the table \e[0m"
{{- else -}}
# Edits of documents whose save failed earlier are still in doc_changes after the shutdown. Dropping the table
# would delete them, so stop here and switch the server back on (the post-{{ .hook }} hook does not run when this job fails).
resume_server() (
{{ include "ds.resumeServer.script" $ctx | indent 2 }}
)
{{- if eq $db.dbType "postgres" }}
db_scalar() {
  PGPASSWORD=$DB_PWD psql --host={{ $db.dbHost }} --port={{ $db.dbPort }} --user={{ $db.dbUser }} --dbname={{ $db.dbName }} \
    --variable=ON_ERROR_STOP=ON -tA -c "$1"
}
db_table() {
  PGPASSWORD=$DB_PWD psql --host={{ $db.dbHost }} --port={{ $db.dbPort }} --user={{ $db.dbUser }} --dbname={{ $db.dbName }} \
    --variable=ON_ERROR_STOP=ON -A -F ' | ' -P footer=off -c "$1"
}
EXISTS_SQL="SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = current_schema() AND table_name = 'doc_changes'"
LIST_SQL="SELECT tenant, id, COUNT(*) AS changes, MAX(change_date) AS last_change FROM doc_changes GROUP BY tenant, id ORDER BY MAX(change_date) LIMIT 50"
{{- else if or (eq $db.dbType "mysql") (eq $db.dbType "mariadb") }}
db_scalar() {
  mysql -h {{ $db.dbHost }} -P {{ $db.dbPort }} -u {{ $db.dbUser }} -p$DB_PWD -N -B -e "$1" {{ $db.dbName }}
}
db_table() {
  mysql -h {{ $db.dbHost }} -P {{ $db.dbPort }} -u {{ $db.dbUser }} -p$DB_PWD -B -e "$1" {{ $db.dbName }}
}
EXISTS_SQL="SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = DATABASE() AND table_name = 'doc_changes'"
LIST_SQL="SELECT tenant, id, COUNT(*) AS changes, MAX(change_date) AS last_change FROM doc_changes GROUP BY tenant, id ORDER BY MAX(change_date) LIMIT 50"
{{- else if eq $db.dbType "mssql" }}
db_scalar() {
  /opt/mssql-tools18/bin/sqlcmd -S {{ $db.dbHost }},{{ $db.dbPort }} -U {{ $db.dbUser }} -P $DB_PWD -d {{ $db.dbName }} \
    -C -b -h -1 -W -Q "SET NOCOUNT ON; $1"
}
db_table() {
  /opt/mssql-tools18/bin/sqlcmd -S {{ $db.dbHost }},{{ $db.dbPort }} -U {{ $db.dbUser }} -P $DB_PWD -d {{ $db.dbName }} \
    -C -b -W -s '|' -Q "SET NOCOUNT ON; $1"
}
EXISTS_SQL="SELECT COUNT(*) FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_SCHEMA = SCHEMA_NAME() AND TABLE_NAME = 'doc_changes'"
LIST_SQL="SELECT TOP 50 tenant, id, COUNT(*) AS changes, MAX(change_date) AS last_change FROM doc_changes GROUP BY tenant, id ORDER BY MAX(change_date)"
{{- else if eq $db.dbType "oracle" }}
db_scalar() {
  printf 'SET HEADING OFF FEEDBACK OFF PAGESIZE 0\n%s;\nEXIT;\n' "$1" | \
    sqlplus -s -L {{ $db.dbUser }}/$DB_PWD@//{{ $db.dbHost }}:{{ $db.dbPort }}/{{ $db.dbName }}
}
db_table() {
  printf 'SET FEEDBACK OFF PAGESIZE 100 LINESIZE 200\nCOLUMN tenant FORMAT A20\nCOLUMN id FORMAT A60\nCOLUMN changes FORMAT 9999999\nCOLUMN last_change FORMAT A32\n%s;\nEXIT;\n' "$1" | \
    sqlplus -s -L {{ $db.dbUser }}/$DB_PWD@//{{ $db.dbHost }}:{{ $db.dbPort }}/{{ $db.dbName }}
}
EXISTS_SQL="SELECT COUNT(*) FROM user_tables WHERE table_name = 'DOC_CHANGES'"
LIST_SQL="SELECT * FROM (SELECT tenant, id, COUNT(*) AS changes, MAX(change_date) AS last_change FROM doc_changes GROUP BY tenant, id ORDER BY MAX(change_date)) WHERE ROWNUM <= 50"
{{- end }}
# A missing table holds no edits (for example a new, empty database). A few tries: a save that the shutdown saw
# finish can still be deleting its rows.
UNSAVED=""
for _ in 1 2 3 4 5 6; do
  EXISTS="$(db_scalar "${EXISTS_SQL}" | tr -d '[:space:]')"
  if [ "${EXISTS}" = "0" ]; then
    UNSAVED=0
    break
  fi
  if [ "${EXISTS}" = "1" ]; then
    UNSAVED="$(db_scalar "SELECT COUNT(*) FROM doc_changes" | tr -d '[:space:]')"
    [ "${UNSAVED}" = "0" ] && break
  fi
  sleep 5
done
if [ "${UNSAVED}" != "0" ]; then
  if [[ "${UNSAVED}" =~ ^[0-9]+$ ]]; then
    echo -e "\e[0;31m doc_changes still holds ${UNSAVED} unsaved change(s) of documents that nobody has open. The tables are not dropped and the {{ .hook }} stops, so that these edits are not lost. \e[0m"
    echo "The documents (document key, number of changes, last change; at most 50):"
    db_table "${LIST_SQL}"
    echo "To keep the edits: open each of these documents once in the editor and close it, so that it is saved, then run the {{ .hook }} again."
    echo "The key is not a file name. If the file changed in the storage since, opening it uses a new key and these edits cannot be recovered."
{{- if eq .hook "rollback" }}
    echo "helm rollback cannot take values and runs the hook of the revision you roll back to. To drop them anyway (the edits are lost): run helm upgrade to the old version with {{ .name }}=true, and set it back to false afterwards."
{{- else }}
    echo "To drop them anyway (the edits are lost): set {{ .name }}=true for this {{ .hook }} only, and set it back to false afterwards."
{{- end }}
    CODE={{ include "ds.unsavedChanges.exitCode" . }}
  else
    echo -e "\e[0;31m doc_changes could not be checked for unsaved edits. The tables are not dropped and the {{ .hook }} stops. \e[0m"
    CODE=1
  fi
  DEADLINE_SECONDS=90 resume_server
  exit "${CODE}"
fi
echo -e "\e[0;32m No unsaved changes in doc_changes \e[0m"
{{- end -}}
{{- end -}}
{{- end -}}
